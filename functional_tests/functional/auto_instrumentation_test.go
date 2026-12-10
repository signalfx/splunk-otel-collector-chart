// Copyright Splunk Inc.
// SPDX-License-Identifier: Apache-2.0

package functional

import (
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/open-telemetry/opentelemetry-collector-contrib/pkg/golden"
	"github.com/open-telemetry/opentelemetry-collector-contrib/pkg/pdatatest/ptracetest"
	"github.com/stretchr/testify/require"
	"go.opentelemetry.io/collector/consumer/consumertest"
	"go.opentelemetry.io/collector/pdata/pcommon"
	"go.opentelemetry.io/collector/pdata/pmetric"
	"go.opentelemetry.io/collector/pdata/ptrace"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/client-go/kubernetes"
	"k8s.io/client-go/tools/clientcmd"

	"github.com/signalfx/splunk-otel-collector-chart/functional_tests/internal"
)

func maskScopeVersion(traces ptrace.Traces) {
	rss := traces.ResourceSpans()
	for i := 0; i < rss.Len(); i++ {
		rs := rss.At(i)
		for j := 0; j < rs.ScopeSpans().Len(); j++ {
			ss := rs.ScopeSpans().At(j)
			ss.Scope().SetVersion("")
		}
	}
}

func maskSpanParentID(traces ptrace.Traces) {
	rss := traces.ResourceSpans()
	for i := 0; i < rss.Len(); i++ {
		rs := rss.At(i)
		for j := 0; j < rs.ScopeSpans().Len(); j++ {
			ss := rs.ScopeSpans().At(j)
			for k := 0; k < ss.Spans().Len(); k++ {
				span := ss.Spans().At(k)
				span.SetParentSpanID(pcommon.NewSpanIDEmpty())
			}
		}
	}
}

func testNodeJSTraces(t *testing.T) {
	tracesConsumer := globalSinks.tracesConsumer

	var expectedTraces ptrace.Traces
	expectedTracesFile := filepath.Join(testDir, expectedValuesDir, "expected_nodejs_traces.yaml")
	expectedTraces, err := golden.ReadTraces(expectedTracesFile)
	require.NoError(t, err)
	internal.ClearTraceSchemaURLs(expectedTraces)

	internal.WaitForTraces(t, 10, tracesConsumer)

	var selectedTrace *ptrace.Traces

	require.Eventually(t, func() bool {
		for i := len(tracesConsumer.AllTraces()) - 1; i >= 0; i-- {
			trace := tracesConsumer.AllTraces()[i]
			if val, ok := trace.ResourceSpans().At(0).Resource().Attributes().Get("telemetry.sdk.language"); ok && strings.Contains(val.Str(), "nodejs") {
				if expectedTraces.SpanCount() == trace.SpanCount() && expectedTraces.ResourceSpans().Len() == trace.ResourceSpans().Len() {
					selectedTrace = &trace
					break
				}
			}
		}
		return selectedTrace != nil
	}, 3*time.Minute, 5*time.Second)
	require.NotNil(t, selectedTrace)

	maskScopeVersion(*selectedTrace)
	maskScopeVersion(expectedTraces)
	internal.ClearTraceSchemaURLs(*selectedTrace)

	internal.MaybeWriteUpdateExpectedTracesResults(t, expectedTracesFile, selectedTrace)
	err = ptracetest.CompareTraces(expectedTraces, *selectedTrace,
		ptracetest.IgnoreResourceAttributeValue("container.id"),
		ptracetest.IgnoreResourceAttributeValue("host.arch"),
		ptracetest.IgnoreResourceAttributeValue("k8s.deployment.name"),
		ptracetest.IgnoreResourceAttributeValue("k8s.pod.ip"),
		ptracetest.IgnoreResourceAttributeValue("k8s.pod.name"),
		ptracetest.IgnoreResourceAttributeValue("k8s.pod.uid"),
		ptracetest.IgnoreResourceAttributeValue("k8s.replicaset.name"),
		ptracetest.IgnoreResourceAttributeValue("os.version"),
		ptracetest.IgnoreResourceAttributeValue("process.pid"),
		ptracetest.IgnoreResourceAttributeValue("splunk.distro.version"),
		ptracetest.IgnoreResourceAttributeValue("process.runtime.version"),
		ptracetest.IgnoreResourceAttributeValue("process.command"),
		ptracetest.IgnoreResourceAttributeValue("process.command_args"),
		ptracetest.IgnoreResourceAttributeValue("process.executable.path"),
		ptracetest.IgnoreResourceAttributeValue("process.owner"),
		ptracetest.IgnoreResourceAttributeValue("process.runtime.description"),
		ptracetest.IgnoreResourceAttributeValue("splunk.zc.method"),
		ptracetest.IgnoreResourceAttributeValue("telemetry.distro.version"),
		ptracetest.IgnoreResourceAttributeValue("telemetry.sdk.version"),
		ptracetest.IgnoreResourceAttributeValue("service.instance.id"),
		ptracetest.IgnoreSpanAttributeValue("http.user_agent"),
		ptracetest.IgnoreSpanAttributeValue("net.peer.port"),
		ptracetest.IgnoreSpanAttributeValue("network.peer.port"),
		ptracetest.IgnoreSpanAttributeValue("os.version"),
		ptracetest.IgnoreTraceID(),
		ptracetest.IgnoreSpanID(),
		ptracetest.IgnoreStartTimestamp(),
		ptracetest.IgnoreEndTimestamp(),
		ptracetest.IgnoreResourceSpansOrder(),
		ptracetest.IgnoreScopeSpansOrder(),
		ptracetest.IgnoreScopeSpanInstrumentationScopeVersion(),
	)
	require.NoError(t, err)
}

func testPythonTraces(t *testing.T) {
	tracesConsumer := globalSinks.tracesConsumer

	var expectedTraces ptrace.Traces
	expectedTracesFile := filepath.Join(testDir, expectedValuesDir, "expected_python_traces.yaml")
	expectedTraces, err := golden.ReadTraces(expectedTracesFile)
	require.NoError(t, err)
	internal.ClearTraceSchemaURLs(expectedTraces)

	internal.WaitForTraces(t, 10, tracesConsumer)

	var selectedTrace *ptrace.Traces

	read := 0
	require.Eventually(t, func() bool {
		for i := len(tracesConsumer.AllTraces()) - 1; i >= read; i-- {
			trace := tracesConsumer.AllTraces()[i]
			if val, ok := trace.ResourceSpans().At(0).Resource().Attributes().Get("telemetry.sdk.language"); ok && strings.Contains(val.Str(), "python") {
				if expectedTraces.SpanCount() == trace.SpanCount() && expectedTraces.ResourceSpans().Len() == trace.ResourceSpans().Len() {
					selectedTrace = &trace
					break
				}
			}
		}
		read = len(tracesConsumer.AllTraces()) - 1
		return selectedTrace != nil
	}, 1*time.Minute, 5*time.Second)
	require.NotNil(t, selectedTrace)

	maskScopeVersion(*selectedTrace)
	maskScopeVersion(expectedTraces)
	internal.ClearTraceSchemaURLs(*selectedTrace)

	internal.MaybeWriteUpdateExpectedTracesResults(t, expectedTracesFile, selectedTrace)
	err = ptracetest.CompareTraces(expectedTraces, *selectedTrace,
		ptracetest.IgnoreResourceAttributeValue("container.id"),
		ptracetest.IgnoreResourceAttributeValue("host.arch"),
		ptracetest.IgnoreResourceAttributeValue("k8s.deployment.name"),
		ptracetest.IgnoreResourceAttributeValue("k8s.pod.ip"),
		ptracetest.IgnoreResourceAttributeValue("k8s.pod.name"),
		ptracetest.IgnoreResourceAttributeValue("k8s.pod.uid"),
		ptracetest.IgnoreResourceAttributeValue("k8s.replicaset.name"),
		ptracetest.IgnoreResourceAttributeValue("os.version"),
		ptracetest.IgnoreResourceAttributeValue("process.pid"),
		ptracetest.IgnoreResourceAttributeValue("splunk.distro.version"),
		ptracetest.IgnoreResourceAttributeValue("process.runtime.version"),
		ptracetest.IgnoreResourceAttributeValue("process.command"),
		ptracetest.IgnoreResourceAttributeValue("process.command_args"),
		ptracetest.IgnoreResourceAttributeValue("process.executable.path"),
		ptracetest.IgnoreResourceAttributeValue("process.owner"),
		ptracetest.IgnoreResourceAttributeValue("process.runtime.description"),
		ptracetest.IgnoreResourceAttributeValue("splunk.zc.method"),
		ptracetest.IgnoreResourceAttributeValue("telemetry.distro.version"),
		ptracetest.IgnoreResourceAttributeValue("telemetry.sdk.version"),
		ptracetest.IgnoreResourceAttributeValue("service.instance.id"),
		ptracetest.IgnoreResourceAttributeValue("telemetry.auto.version"),
		ptracetest.IgnoreSpanAttributeValue("http.user_agent"),
		ptracetest.IgnoreSpanAttributeValue("net.peer.port"),
		ptracetest.IgnoreSpanAttributeValue("network.peer.port"),
		ptracetest.IgnoreSpanAttributeValue("os.version"),
		ptracetest.IgnoreTraceID(),
		ptracetest.IgnoreSpanID(),
		ptracetest.IgnoreStartTimestamp(),
		ptracetest.IgnoreEndTimestamp(),
		ptracetest.IgnoreResourceSpansOrder(),
		ptracetest.IgnoreScopeSpansOrder(),
	)
	require.NoError(t, err)
}

func testJavaTraces(t *testing.T) {
	tracesConsumer := globalSinks.tracesConsumer

	var expectedTraces ptrace.Traces
	expectedTracesFile := filepath.Join(testDir, expectedValuesDir, "expected_java_traces.yaml")
	expectedTraces, err := golden.ReadTraces(expectedTracesFile)
	require.NoError(t, err)
	internal.ClearTraceSchemaURLs(expectedTraces)

	internal.WaitForTraces(t, 10, tracesConsumer)

	var selectedTrace *ptrace.Traces

	require.Eventually(t, func() bool {
		for i := len(tracesConsumer.AllTraces()) - 1; i >= 0; i-- {
			trace := tracesConsumer.AllTraces()[i]
			if val, ok := trace.ResourceSpans().At(0).Resource().Attributes().Get("telemetry.sdk.language"); ok && strings.Contains(val.Str(), "java") {
				if expectedTraces.SpanCount() == trace.SpanCount() && expectedTraces.ResourceSpans().Len() == trace.ResourceSpans().Len() {
					selectedTrace = &trace
					break
				}
			}
		}
		return selectedTrace != nil
	}, 3*time.Minute, 5*time.Second)
	require.NotNil(t, selectedTrace)

	maskScopeVersion(*selectedTrace)
	maskScopeVersion(expectedTraces)
	internal.ClearTraceSchemaURLs(*selectedTrace)

	internal.MaybeWriteUpdateExpectedTracesResults(t, expectedTracesFile, selectedTrace)
	err = ptracetest.CompareTraces(expectedTraces, *selectedTrace,
		ptracetest.IgnoreResourceEntityRefs(),
		ptracetest.IgnoreResourceAttributeValue("host.name"),
		ptracetest.IgnoreResourceAttributeValue("k8s.node.name"),
		ptracetest.IgnoreResourceAttributeValue("os.description"),
		ptracetest.IgnoreResourceAttributeValue("process.pid"),
		ptracetest.IgnoreResourceAttributeValue("container.id"),
		ptracetest.IgnoreResourceAttributeValue("k8s.deployment.name"),
		ptracetest.IgnoreResourceAttributeValue("k8s.pod.ip"),
		ptracetest.IgnoreResourceAttributeValue("k8s.pod.name"),
		ptracetest.IgnoreResourceAttributeValue("k8s.pod.uid"),
		ptracetest.IgnoreResourceAttributeValue("k8s.replicaset.name"),
		ptracetest.IgnoreResourceAttributeValue("os.version"),
		ptracetest.IgnoreResourceAttributeValue("host.arch"),
		ptracetest.IgnoreResourceAttributeValue("telemetry.sdk.version"),
		ptracetest.IgnoreResourceAttributeValue("telemetry.auto.version"),
		ptracetest.IgnoreResourceAttributeValue("telemetry.distro.version"),
		ptracetest.IgnoreResourceAttributeValue("splunk.distro.version"),
		ptracetest.IgnoreResourceAttributeValue("splunk.zc.method"),
		ptracetest.IgnoreResourceAttributeValue("service.instance.id"),
		ptracetest.IgnoreSpanAttributeValue("network.peer.port"),
		ptracetest.IgnoreSpanAttributeValue("net.sock.peer.port"),
		ptracetest.IgnoreSpanAttributeValue("thread.id"),
		ptracetest.IgnoreSpanAttributeValue("thread.name"),
		ptracetest.IgnoreSpanAttributeValue("os.version"),
		ptracetest.IgnoreTraceID(),
		ptracetest.IgnoreSpanID(),
		ptracetest.IgnoreStartTimestamp(),
		ptracetest.IgnoreEndTimestamp(),
		ptracetest.IgnoreResourceSpansOrder(),
		ptracetest.IgnoreScopeSpansOrder(),
	)
	require.NoError(t, err)
}

func testDotNetTraces(t *testing.T) {
	tracesConsumer := globalSinks.tracesConsumer

	var expectedTraces ptrace.Traces
	expectedTracesFile := filepath.Join(testDir, expectedValuesDir, "expected_dotnet_traces.yaml")
	expectedTraces, err := golden.ReadTraces(expectedTracesFile)
	require.NoError(t, err)
	internal.ClearTraceSchemaURLs(expectedTraces)

	internal.WaitForTraces(t, 30, tracesConsumer)
	var selectedTrace *ptrace.Traces

	require.Eventually(t, func() bool {
		for i := len(tracesConsumer.AllTraces()) - 1; i >= 0; i-- {
			trace := tracesConsumer.AllTraces()[i]
			if val, ok := trace.ResourceSpans().At(0).Resource().Attributes().Get("telemetry.sdk.language"); ok && strings.Contains(val.Str(), "dotnet") {
				if expectedTraces.SpanCount() == trace.SpanCount() && expectedTraces.ResourceSpans().Len() == trace.ResourceSpans().Len() {
					selectedTrace = &trace
					break
				}
			}
		}
		return selectedTrace != nil
	}, 3*time.Minute, 5*time.Second)
	require.NotNil(t, selectedTrace)

	maskScopeVersion(*selectedTrace)
	maskScopeVersion(expectedTraces)
	maskSpanParentID(*selectedTrace)
	maskSpanParentID(expectedTraces)
	internal.ClearTraceSchemaURLs(*selectedTrace)

	internal.MaybeWriteUpdateExpectedTracesResults(t, expectedTracesFile, selectedTrace)
	err = ptracetest.CompareTraces(expectedTraces, *selectedTrace,
		ptracetest.IgnoreResourceAttributeValue("host.name"),
		ptracetest.IgnoreResourceAttributeValue("k8s.node.name"),
		ptracetest.IgnoreResourceAttributeValue("container.id"),
		ptracetest.IgnoreResourceAttributeValue("k8s.deployment.name"),
		ptracetest.IgnoreResourceAttributeValue("k8s.pod.ip"),
		ptracetest.IgnoreResourceAttributeValue("k8s.pod.name"),
		ptracetest.IgnoreResourceAttributeValue("k8s.pod.uid"),
		ptracetest.IgnoreResourceAttributeValue("k8s.replicaset.name"),
		ptracetest.IgnoreResourceAttributeValue("telemetry.distro.version"),
		ptracetest.IgnoreResourceAttributeValue("telemetry.sdk.version"),
		ptracetest.IgnoreResourceAttributeValue("telemetry.auto.version"),
		ptracetest.IgnoreResourceAttributeValue("splunk.distro.version"),
		ptracetest.IgnoreResourceAttributeValue("splunk.zc.method"),
		ptracetest.IgnoreResourceAttributeValue("service.instance.id"),
		ptracetest.IgnoreSpanAttributeValue("net.sock.peer.port"),
		ptracetest.IgnoreSpanAttributeValue("thread.id"),
		ptracetest.IgnoreSpanAttributeValue("thread.name"),
		ptracetest.IgnoreSpanAttributeValue("os.version"),
		ptracetest.IgnoreTraceID(),
		ptracetest.IgnoreSpanID(),
		ptracetest.IgnoreStartTimestamp(),
		ptracetest.IgnoreEndTimestamp(),
		ptracetest.IgnoreResourceSpansOrder(),
		ptracetest.IgnoreScopeSpansOrder(),
	)
	require.NoError(t, err)
}

// assertMetricsFromApp checks names from a specific application identified by
// telemetry.sdk.language and service.name.
func assertMetricsFromApp(t *testing.T, mc *consumertest.MetricsSink, sdkLanguage, serviceName, assertionFile string) {
	internal.AssertMetricNames(t, mc, filepath.Join(testDir, assertionFile), 3*time.Minute, 10*time.Second,
		func(resAttrs pcommon.Map, metric pmetric.Metric) bool {
			if hasAttrMatch(resAttrs, "telemetry.sdk.language", sdkLanguage) && hasAttrMatch(resAttrs, "service.name", serviceName) {
				return true
			}
			return metricDataPointsHaveAttrs(metric, "telemetry.sdk.language", sdkLanguage, "service.name", serviceName)
		})
}

func testJavaMetrics(t *testing.T) {
	assertMetricsFromApp(t, globalSinks.agentMetricsConsumer, "java", "java-test", "expected_java_metric_names_assertion.yaml")
}

func testNodeJSMetrics(t *testing.T) {
	assertMetricsFromApp(t, globalSinks.agentMetricsConsumer, "nodejs", "nodejs-test", "expected_nodejs_metric_names_assertion.yaml")
}

func testDotNetMetrics(t *testing.T) {
	assertMetricsFromApp(t, globalSinks.agentMetricsConsumer, "dotnet", "dotnet-test", "expected_dotnet_metric_names_assertion.yaml")
}

func testPythonMetrics(t *testing.T) {
	assertMetricsFromApp(t, globalSinks.agentMetricsConsumer, "python", "python-test", "expected_python_metric_names_assertion.yaml")
}

// Profiling tests — verify expected profiling types arrive for each language.
// HEC round-trip: com.splunk.sourcetype → resource attr (HEC metadata);
// identity + profiling.data.type → log record attrs (HEC fields).
// Python does not support memory profiling option.

func testJavaProfiling(t *testing.T) {
	kubeConfig, err := clientcmd.BuildConfigFromFlags("", requireEnv(t, "KUBECONFIG"))
	require.NoError(t, err)
	client, err := kubernetes.NewForConfig(kubeConfig)
	require.NoError(t, err)
	pods, err := client.CoreV1().Pods(internal.DefaultNamespace).List(t.Context(), metav1.ListOptions{
		LabelSelector: "app=java-test",
	})
	require.NoError(t, err)
	require.Len(t, pods.Items, 1)
	var containerID string
	for _, status := range pods.Items[0].Status.ContainerStatuses {
		if status.Name == "java-test" {
			_, containerID, _ = strings.Cut(status.ContainerID, "://")
			break
		}
	}
	require.NotEmpty(t, containerID, "Kubernetes did not report a runtime ID for the Java container")

	t.Run("JVM metric container ID from Kubernetes", func(t *testing.T) {
		require.Eventuallyf(t, func() bool {
			return hasJavaMetricContainerID(containerID)
		}, 3*time.Minute, 5*time.Second, "no java-test jvm.memory.used point with container.id %q", containerID)
	})
	checkProfilingFromApp(t, "java", "java-test", []string{"cpu", "allocation"}, containerID)
}

func hasJavaMetricContainerID(containerID string) bool {
	for _, metrics := range globalSinks.agentMetricsConsumer.AllMetrics() {
		for _, resourceMetrics := range metrics.ResourceMetrics().All() {
			for _, scopeMetrics := range resourceMetrics.ScopeMetrics().All() {
				for _, metric := range scopeMetrics.Metrics().All() {
					if metric.Name() == "jvm.memory.used" && metricDataPointsHaveAttrs(metric,
						"telemetry.sdk.language", "java", "service.name", "java-test", "container.id", containerID) {
						return true
					}
				}
			}
		}
	}
	return false
}

func testNodeJSProfiling(t *testing.T) {
	checkProfilingFromApp(t, "nodejs", "nodejs-test", []string{"cpu", "allocation"}, "")
}

func testDotNetProfiling(t *testing.T) {
	checkProfilingFromApp(t, "dotnet", "dotnet-test", []string{"cpu", "allocation"}, "")
}

func testPythonProfiling(t *testing.T) {
	checkProfilingFromApp(t, "python", "python-test", []string{"cpu"}, "")
}

func checkProfilingFromApp(t *testing.T, sdkLanguage, serviceName string, profilingTypes []string, containerID string) {
	lc := globalSinks.logsConsumer
	label := sdkLanguage + "/" + serviceName
	for _, pt := range profilingTypes {
		t.Run(pt, func(t *testing.T) {
			require.Eventuallyf(t, func() bool {
				return hasProfilingFromApp(lc, sdkLanguage, serviceName, pt, containerID)
			}, 3*time.Minute, 5*time.Second,
				"no %s profiling logs for %s within timeout (expected container.id if set: %q)", pt, label, containerID)
			t.Logf("Received %s profiling logs from %s", pt, label)
		})
	}
}

// hasProfilingFromApp finds a profiling log record matching the given identity
// and profiling type, and the container ID when expected.
func hasProfilingFromApp(lc *consumertest.LogsSink, sdkLanguage, serviceName, profilingType, containerID string) bool {
	for _, logs := range lc.AllLogs() {
		for i := 0; i < logs.ResourceLogs().Len(); i++ {
			rl := logs.ResourceLogs().At(i)
			if !hasAttrMatch(rl.Resource().Attributes(), "com.splunk.sourcetype", "otel.profiling") {
				continue
			}
			for j := 0; j < rl.ScopeLogs().Len(); j++ {
				sl := rl.ScopeLogs().At(j)
				for k := 0; k < sl.LogRecords().Len(); k++ {
					recAttrs := sl.LogRecords().At(k).Attributes()
					if hasAttrMatch(recAttrs, "telemetry.sdk.language", sdkLanguage) &&
						hasAttrMatch(recAttrs, "service.name", serviceName) &&
						hasAttrMatch(recAttrs, "profiling.data.type", profilingType) &&
						(containerID == "" || hasAttrMatch(recAttrs, "container.id", containerID)) {
						return true
					}
				}
			}
		}
	}
	return false
}
