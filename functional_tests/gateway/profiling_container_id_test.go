// Copyright Splunk Inc.
// SPDX-License-Identifier: Apache-2.0

package gateway

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/stretchr/testify/require"
	"go.opentelemetry.io/collector/consumer/consumertest"
	"go.opentelemetry.io/collector/pdata/pcommon"
	"go.opentelemetry.io/collector/pdata/plog"
	"go.opentelemetry.io/collector/pdata/plog/plogotlp"
	"go.opentelemetry.io/collector/pdata/pmetric"
	"go.opentelemetry.io/collector/pdata/pmetric/pmetricotlp"
	corev1 "k8s.io/api/core/v1"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/client-go/kubernetes"

	"github.com/signalfx/splunk-otel-collector-chart/functional_tests/internal"
)

type profilingCollectorConfig struct {
	gateway         bool
	enrichAgent     bool
	renameFieldsSck bool
}

type profilingFixture struct {
	client       *kubernetes.Clientset
	pod          *corev1.Pod
	agent        string
	runtimeID    string
	metrics      *consumertest.MetricsSink
	profiles     *consumertest.LogsSink
	platformLogs *consumertest.LogsSink
}

func newProfilingFixture(t *testing.T, cfg profilingCollectorConfig) profilingFixture {
	t.Helper()
	const platformLogsPort = 8100
	kubeConfig := getEnvVar(t, "KUBECONFIG")
	if os.Getenv("TEARDOWN_BEFORE_SETUP") == "true" {
		internal.ChartUninstall(t, kubeConfig)
	}
	internal.SetupSignalFxAPIServer(t)
	metrics := internal.SetupSignalfxReceiver(t, internal.SignalFxReceiverPort)
	profiles := internal.SetupHECLogsSink(t)
	var platformLogs *consumertest.LogsSink
	if cfg.renameFieldsSck {
		platformLogs = internal.SetupHECLogsSinkOnPort(t, platformLogsPort)
	}
	t.Cleanup(func() {
		if os.Getenv("SKIP_TEARDOWN") != "true" {
			internal.ChartUninstall(t, kubeConfig)
		}
	})
	if os.Getenv("SKIP_SETUP") != "true" {
		host := internal.HostEndpoint(t)
		internal.ChartInstallOrUpgrade(t, kubeConfig, filepath.Join(testDir, "profiling_container_id_values.tmpl"), map[string]any{
			"APIURL":          internal.HostPortHTTP(host, internal.SignalFxAPIPort),
			"IngestURL":       internal.HostPortHTTP(host, internal.SignalFxReceiverPort),
			"LogsURL":         internal.HostPortHTTP(host, internal.HECLogsReceiverPort),
			"PlatformLogsURL": internal.HostPortHTTP(host, platformLogsPort),
			"Gateway":         cfg.gateway,
			"EnrichAgent":     cfg.enrichAgent,
			"RenameFieldsSck": cfg.renameFieldsSck,
		}, 0, internal.GetDefaultChartOptions())
	}

	client, err := internal.GetKubeClient(kubeConfig)
	require.NoError(t, err)
	pod, runtimeID := createProfilingTestPod(t, client)
	agents, err := client.CoreV1().Pods(internal.DefaultNamespace).List(t.Context(), metav1.ListOptions{
		LabelSelector: internal.AgentLabelSelector,
		FieldSelector: "spec.nodeName=" + pod.Spec.NodeName,
	})
	require.NoError(t, err)
	require.Len(t, agents.Items, 1)
	return profilingFixture{
		client: client, pod: pod, agent: agents.Items[0].Name, runtimeID: runtimeID,
		metrics: metrics, profiles: profiles, platformLogs: platformLogs,
	}
}

func Test_ProfilingContainerID(t *testing.T) {
	fixture := newProfilingFixture(t, profilingCollectorConfig{gateway: true})
	cases := []struct {
		name, uid, ip, container, expectedID string
		profiles                             bool
	}{
		{"agent to gateway profiling", string(fixture.pod.UID), "", "app", fixture.runtimeID, true},
		{"pod association override", "00000000-0000-0000-0000-000000000001", fixture.pod.Status.PodIP, "app", "", false},
		{"regex metadata mapping", string(fixture.pod.UID), fixture.pod.Status.PodIP, "app", fixture.runtimeID, false},
		{"lookup miss", string(fixture.pod.UID), fixture.pod.Status.PodIP, "unknown-container", "", false},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			service := "profiling-kind-" + strings.ReplaceAll(tc.name, " ", "-")
			resource := map[string]string{
				"service.name": service, "telemetry.sdk.language": "java",
				"k8s.pod.uid": tc.uid, "k8s.container.name": tc.container,
			}
			if tc.ip != "" {
				resource["k8s.pod.ip"] = tc.ip
			}
			assertProfilingMetric(t, fixture, resource, tc.expectedID)
			if tc.profiles {
				assertProfiles(t, fixture, resource)
			}
		})
	}
}

func Test_ProfilingContainerIDCollectorConfigurations(t *testing.T) {
	cases := []struct {
		name string
		cfg  profilingCollectorConfig
	}{
		{"forwarding agent enrichment", profilingCollectorConfig{gateway: true, enrichAgent: true}},
		{"gateway SCK field renaming", profilingCollectorConfig{gateway: true, renameFieldsSck: true}},
		{"agent SCK field renaming", profilingCollectorConfig{renameFieldsSck: true}},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			fixture := newProfilingFixture(t, tc.cfg)
			resource := map[string]string{
				"service.name":           "profiling-kind-" + strings.ReplaceAll(tc.name, " ", "-"),
				"telemetry.sdk.language": "java",
				"k8s.pod.uid":            string(fixture.pod.UID),
				"k8s.container.name":     "app",
			}
			assertProfilingMetric(t, fixture, resource, fixture.runtimeID)
			assertProfiles(t, fixture, resource)
			if tc.cfg.renameFieldsSck {
				assertPlatformSCKLog(t, fixture, resource)
			}
		})
	}
}

func assertProfilingMetric(t *testing.T, fixture profilingFixture, resource map[string]string, expectedID string) {
	t.Helper()
	var attrs pcommon.Map
	require.Eventually(t, func() bool {
		sendProfilingTestMetric(t, fixture.client, fixture.agent, resource)
		var found bool
		attrs, found = profilingMetricAttrs(fixture.metrics, resource["service.name"], expectedID)
		return found
	}, time.Minute, time.Second, "missing JVM metric for %s with expected container ID %q", resource["service.name"], expectedID)
	id, present := attrs.Get("container.id")
	if expectedID == "" {
		require.False(t, present, "no container ID should be exported on a lookup miss")
		return
	}
	require.True(t, present, "expected a container ID from Kubernetes")
	require.Equal(t, expectedID, id.Str())
}

func assertProfiles(t *testing.T, fixture profilingFixture, resource map[string]string) {
	t.Helper()
	sendProfilingTestLogs(t, fixture, resource, "cpu", "allocation")
	for _, kind := range []string{"cpu", "allocation"} {
		t.Run(kind, func(t *testing.T) {
			require.Eventually(t, func() bool {
				attrs, ok := profilingLogAttrs(fixture.profiles, "otel.profiling", resource["service.name"], kind)
				return ok && attrEquals(attrs, "container.id", fixture.runtimeID)
			}, time.Minute, time.Second, "missing %s profile log with the Kubernetes runtime ID", kind)
		})
	}
}

func assertPlatformSCKLog(t *testing.T, fixture profilingFixture, resource map[string]string) {
	t.Helper()
	sendProfilingTestLogs(t, fixture, resource)
	var attrs pcommon.Map
	require.Eventually(t, func() bool {
		var found bool
		attrs, found = profilingLogAttrs(fixture.platformLogs, "", resource["service.name"], "")
		return found
	}, time.Minute, time.Second, "missing regular log exported to Splunk Platform")
	legacyID, present := attrs.Get("container_id")
	require.True(t, present, "expected the SCK container_id field")
	require.Equal(t, fixture.runtimeID, legacyID.Str())
	_, present = attrs.Get("container.id")
	require.False(t, present, "the SCK export should omit the OpenTelemetry field")
}

func profilingMetricAttrs(metrics *consumertest.MetricsSink, service, expectedID string) (pcommon.Map, bool) {
	for _, batch := range metrics.AllMetrics() {
		for _, rm := range batch.ResourceMetrics().All() {
			for _, sm := range rm.ScopeMetrics().All() {
				for _, metric := range sm.Metrics().All() {
					if metric.Name() != "jvm.memory.used" || metric.Type() != pmetric.MetricTypeGauge {
						continue
					}
					for _, point := range metric.Gauge().DataPoints().All() {
						attrs := point.Attributes()
						idMatches := attrEquals(attrs, "container.id", expectedID)
						if expectedID == "" {
							_, idPresent := attrs.Get("container.id")
							idMatches = !idPresent
						}
						if attrEquals(attrs, "service.name", service) && idMatches {
							return attrs, true
						}
					}
				}
			}
		}
	}
	return pcommon.Map{}, false
}

func profilingLogAttrs(logs *consumertest.LogsSink, sourcetype, service, kind string) (pcommon.Map, bool) {
	for _, batch := range logs.AllLogs() {
		for _, rl := range batch.ResourceLogs().All() {
			if sourcetype != "" && !attrEquals(rl.Resource().Attributes(), "com.splunk.sourcetype", sourcetype) {
				continue
			}
			for _, sl := range rl.ScopeLogs().All() {
				for _, record := range sl.LogRecords().All() {
					attrs := record.Attributes()
					if attrEquals(attrs, "service.name", service) && (kind == "" || attrEquals(attrs, "profiling.data.type", kind)) {
						return attrs, true
					}
				}
			}
		}
	}
	return pcommon.Map{}, false
}

func attrEquals(attrs pcommon.Map, key, expected string) bool {
	value, ok := attrs.Get(key)
	return ok && value.Str() == expected
}

func createProfilingTestPod(t *testing.T, client *kubernetes.Clientset) (*corev1.Pod, string) {
	t.Helper()
	pods := client.CoreV1().Pods(internal.DefaultNamespace)
	automount := false
	terminationGrace := int64(0)
	created, createErr := pods.Create(t.Context(), &corev1.Pod{
		ObjectMeta: metav1.ObjectMeta{
			GenerateName: "profiling-container-id-test-",
			Annotations: map[string]string{
				"profiling-test.example.com/container.id":                "static-annotation-id",
				"profiling-test.example.com/k8s.container.restart_count": "999",
			},
		},
		Spec: corev1.PodSpec{
			AutomountServiceAccountToken:  &automount,
			TerminationGracePeriodSeconds: &terminationGrace,
			Containers:                    []corev1.Container{{Name: "app", Image: "busybox:1.38.0", Command: []string{"sleep", "3600"}}},
		},
	}, metav1.CreateOptions{})
	require.NoError(t, createErr)
	t.Cleanup(func() {
		if os.Getenv("SKIP_TEARDOWN") != "true" {
			require.NoError(t, pods.Delete(context.WithoutCancel(t.Context()), created.Name, metav1.DeleteOptions{}))
		}
	})
	var pod *corev1.Pod
	var runtimeID string
	require.Eventually(t, func() bool {
		current, err := pods.Get(t.Context(), created.Name, metav1.GetOptions{})
		if err != nil || current.Status.PodIP == "" || len(current.Status.ContainerStatuses) == 0 {
			return false
		}
		_, runtimeID, _ = strings.Cut(current.Status.ContainerStatuses[0].ContainerID, "://")
		pod = current
		return runtimeID != ""
	}, time.Minute, time.Second, "Kubernetes did not report the test container's runtime ID")
	return pod, runtimeID
}

func sendProfilingTestMetric(t *testing.T, client *kubernetes.Clientset, agent string, resource map[string]string) {
	t.Helper()
	request := pmetricotlp.NewExportRequest()
	rm := request.Metrics().ResourceMetrics().AppendEmpty()
	for key, value := range resource {
		rm.Resource().Attributes().PutStr(key, value)
	}
	metric := rm.ScopeMetrics().AppendEmpty().Metrics().AppendEmpty()
	metric.SetName("jvm.memory.used")
	point := metric.SetEmptyGauge().DataPoints().AppendEmpty()
	point.SetTimestamp(pcommon.NewTimestampFromTime(time.Now()))
	point.SetIntValue(1)
	body, err := request.MarshalJSON()
	require.NoError(t, err)
	sendProfilingTestSignal(t, client, agent, "metrics", body)
}

func sendProfilingTestLogs(t *testing.T, fixture profilingFixture, resource map[string]string, kinds ...string) {
	t.Helper()
	request := plogotlp.NewExportRequest()
	rl := request.Logs().ResourceLogs().AppendEmpty()
	for key, value := range resource {
		rl.Resource().Attributes().PutStr(key, value)
	}
	scope := rl.ScopeLogs().AppendEmpty()
	if len(kinds) == 0 {
		appendProfilingTestLog(scope, "regular log fixture")
	} else {
		scope.Scope().SetName("otel.profiling")
		for _, kind := range kinds {
			record := appendProfilingTestLog(scope, "profile fixture")
			record.Attributes().PutStr("com.splunk.sourcetype", "otel.profiling")
			record.Attributes().PutStr("profiling.data.type", kind)
		}
	}
	body, err := request.MarshalJSON()
	require.NoError(t, err)
	sendProfilingTestSignal(t, fixture.client, fixture.agent, "logs", body)
}

func appendProfilingTestLog(scope plog.ScopeLogs, body string) plog.LogRecord {
	record := scope.LogRecords().AppendEmpty()
	record.SetTimestamp(pcommon.NewTimestampFromTime(time.Now()))
	record.Body().SetStr(body)
	return record
}

func sendProfilingTestSignal(t *testing.T, client *kubernetes.Clientset, agent, signal string, body []byte) {
	t.Helper()
	err := client.CoreV1().RESTClient().Post().Namespace(internal.DefaultNamespace).
		Resource("pods").Name("http:"+agent+":4318").SubResource("proxy").Suffix("v1", signal).
		SetHeader("Content-Type", "application/json").Body(body).Do(t.Context()).Error()
	require.NoError(t, err)
}
