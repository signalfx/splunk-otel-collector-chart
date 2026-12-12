{{/* vim: set filetype=mustache: */}}

{{/*
Expand the name of the chart.
*/}}
{{- define "splunk-otel-collector.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "splunk-otel-collector.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default .Chart.Name .Values.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Fail if a collector config override still references Splunk token environment variables
when token file mounting is enabled.
*/}}
{{- define "splunk-otel-collector.failOnTokenEnvVarRefs" -}}
{{- if and .enabled .config -}}
{{- $source := .source -}}
{{- if regexMatch "\\$\\{SPLUNK_[A-Z0-9_]*_TOKEN\\}" (toYaml .config) }}
{{- fail (printf "%s references a Splunk token environment variable (${SPLUNK_*_TOKEN}) while featureGates.mountSplunkSecretAsFile is enabled. Built-in chart configuration reads tokens from mounted Secret files and no longer injects token environment variables. Please update custom collector config to use ${file:/otel/etc/splunk_observability_access_token} or ${file:/otel/etc/splunk_platform_hec_token}." $source) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Whether Splunk tokens should be mounted and read as files instead of environment variables.
*/}}
{{- define "splunk-otel-collector.splunkSecretTokenFileEnabled" -}}
{{- if .Values.featureGates.mountSplunkSecretAsFile }}true{{- else }}false{{- end }}
{{- end -}}

{{/*
Collector config value for the Splunk Observability access token.
*/}}
{{- define "splunk-otel-collector.splunkObservabilityAccessToken" -}}
{{- if eq (include "splunk-otel-collector.splunkSecretTokenFileEnabled" .) "true" -}}
${file:/otel/etc/splunk_observability_access_token}
{{- else -}}
${SPLUNK_OBSERVABILITY_ACCESS_TOKEN}
{{- end -}}
{{- end -}}

{{/*
Collector config value for the Splunk Platform HEC token.
*/}}
{{- define "splunk-otel-collector.splunkPlatformHecToken" -}}
{{- if eq (include "splunk-otel-collector.splunkSecretTokenFileEnabled" .) "true" -}}
${file:/otel/etc/splunk_platform_hec_token}
{{- else -}}
${SPLUNK_PLATFORM_HEC_TOKEN}
{{- end -}}
{{- end -}}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "splunk-otel-collector.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Whether to send data to Splunk Platform endpoint
*/}}
{{- define "splunk-otel-collector.splunkPlatformEnabled" -}}
{{- not (eq .Values.splunkPlatform.endpoint "") }}
{{- end -}}

{{/*
Whether logs should be sent via OTLP to Splunk Connect for OTLP instead of HEC.
*/}}
{{- define "splunk-otel-collector.platformLogsViaOtlpEnabled" -}}
{{- and ((.Values.splunkPlatform.otlpIngest).enabled) .Values.splunkPlatform.logsEnabled }}
{{- end -}}

{{/*
The exporter name for platform logs sent via OTLP (otlp/platform_logs or otlp_http/platform_logs).
*/}}
{{- define "splunk-otel-collector.otlpPlatformLogsExporterName" -}}
{{- if eq .Values.splunkPlatform.otlpIngest.protocol "http" }}otlp_http{{- else }}otlp{{- end }}/platform_logs
{{- end -}}

{{/*
Whether the Splunk Platform secret must be mounted as files for HEC or OTLP TLS.
*/}}
{{- define "splunk-otel-collector.platformTlsSecretMountRequired" -}}
{{- if or
      .Values.splunkPlatform.clientCert
      .Values.splunkPlatform.clientKey
      .Values.splunkPlatform.caFile
      .Values.splunkPlatform.otlpIngest.clientCert
      .Values.splunkPlatform.otlpIngest.clientKey
      .Values.splunkPlatform.otlpIngest.caFile }}true{{- else }}false{{- end }}
{{- end -}}

{{/*
Whether the Splunk Secret must be mounted as files for tokens (i.e. o11y access token or HEC token) or platform TLS.
*/}}
{{- define "splunk-otel-collector.secretMountRequired" -}}
{{- if or
      (and
        (eq (include "splunk-otel-collector.splunkSecretTokenFileEnabled" .) "true")
        (or
          (eq (include "splunk-otel-collector.splunkO11yEnabled" .) "true")
          (eq (include "splunk-otel-collector.platformHecTokenRequired" .) "true")))
      (eq (include "splunk-otel-collector.platformTlsSecretMountRequired" .) "true") }}true{{- else }}false{{- end }}
{{- end -}}

{{/*
Whether the Splunk Secret should be created by the chart.
*/}}
{{- define "splunk-otel-collector.secretCreateRequired" -}}
{{- if and .Values.secret.create (or
      (eq (include "splunk-otel-collector.splunkO11yEnabled" .) "true")
      (eq (include "splunk-otel-collector.platformHecTokenRequired" .) "true")
      .Values.splunkPlatform.clientCert
      .Values.splunkPlatform.clientKey
      .Values.splunkPlatform.caFile
      .Values.splunkPlatform.otlpIngest.clientCert
      .Values.splunkPlatform.otlpIngest.clientKey
      .Values.splunkPlatform.otlpIngest.caFile) }}true{{- else }}false{{- end }}
{{- end -}}

{{/*
Whether data is sent to the Splunk Platform HEC endpoint.
*/}}
{{- define "splunk-otel-collector.platformHecEndpointEnabled" -}}
{{- or
      (and
        (eq (include "splunk-otel-collector.platformLogsEnabled" .) "true")
        (not (eq (include "splunk-otel-collector.platformLogsViaOtlpEnabled" .) "true")))
      (eq (include "splunk-otel-collector.platformMetricsEnabled" .) "true")
      (eq (include "splunk-otel-collector.platformTracesEnabled" .) "true") }}
{{- end -}}

{{/*
Whether Splunk Platform HEC token is required.
*/}}
{{- define "splunk-otel-collector.platformHecTokenRequired" -}}
{{- include "splunk-otel-collector.platformHecEndpointEnabled" . }}
{{- end -}}

{{/*
Whether to send data to Splunk Observability endpoint
*/}}
{{- define "splunk-otel-collector.splunkO11yEnabled" -}}
{{- not (eq .Values.splunkObservability.realm "") }}
{{- end -}}

{{/*
Whether metrics enabled for Splunk Observability, backward compatible.
*/}}
{{- define "splunk-otel-collector.o11yMetricsEnabled" -}}
{{- and (eq (include "splunk-otel-collector.splunkO11yEnabled" .) "true") .Values.splunkObservability.metricsEnabled }}
{{- end -}}

{{/*
Whether traces enabled for Splunk Observability, backward compatible.
*/}}
{{- define "splunk-otel-collector.o11yTracesEnabled" -}}
{{- and (eq (include "splunk-otel-collector.splunkO11yEnabled" .) "true") .Values.splunkObservability.tracesEnabled }}
{{- end -}}

{{/*
Whether Splunk Observability Profiling is enabled.
*/}}
{{- define "splunk-otel-collector.o11yProfilingEnabled" -}}
{{- and (eq (include "splunk-otel-collector.splunkO11yEnabled" .) "true") .Values.splunkObservability.profilingEnabled }}
{{- end -}}

{{/*
Whether logs enabled for Splunk Platform.
*/}}
{{- define "splunk-otel-collector.platformLogsEnabled" -}}
{{- and (eq (include "splunk-otel-collector.splunkPlatformEnabled" .) "true") .Values.splunkPlatform.logsEnabled }}
{{- end -}}

{{/*
Whether metrics enabled for Splunk Platform.
*/}}
{{- define "splunk-otel-collector.platformMetricsEnabled" -}}
{{- and (eq (include "splunk-otel-collector.splunkPlatformEnabled" .) "true") .Values.splunkPlatform.metricsEnabled }}
{{- end -}}

{{/*
Whether traces enabled for Splunk Platform.
*/}}
{{- define "splunk-otel-collector.platformTracesEnabled" -}}
{{- and (eq (include "splunk-otel-collector.splunkPlatformEnabled" .) "true") .Values.splunkPlatform.tracesEnabled }}
{{- end -}}

{{/*
Whether metrics enabled for any destination.
*/}}
{{- define "splunk-otel-collector.metricsEnabled" -}}
{{- or (eq (include "splunk-otel-collector.o11yMetricsEnabled" .) "true") (eq (include "splunk-otel-collector.platformMetricsEnabled" .) "true") }}
{{- end -}}

{{/*
Whether traces enabled for any destination.
*/}}
{{- define "splunk-otel-collector.tracesEnabled" -}}
{{- or (eq (include "splunk-otel-collector.o11yTracesEnabled" .) "true") (eq (include "splunk-otel-collector.platformTracesEnabled" .) "true") }}
{{- end -}}

{{/*
Whether logs enabled for any destination.
*/}}
{{- define "splunk-otel-collector.logsEnabled" -}}
{{- or (eq (include "splunk-otel-collector.platformLogsEnabled" .) "true") (eq (include "splunk-otel-collector.platformLogsViaOtlpEnabled" .) "true") }}
{{- end -}}

{{/*
Whether profiling data is enabled (applicable to Splunk Observability only).
*/}}
{{- define "splunk-otel-collector.profilingEnabled" -}}
{{- include "splunk-otel-collector.o11yProfilingEnabled" . }}
{{- end -}}

{{/*
Define name for the Splunk Secret
*/}}
{{- define "splunk-otel-collector.secret" -}}
{{- default (include "splunk-otel-collector.fullname" .) .Values.secret.name }}
{{- end -}}

{{/*
Define name for the etcd Secret
*/}}
{{- define "splunk-otel-collector.etcdSecret" -}}
{{- if .Values.agent.controlPlaneMetrics.etcd.secret.name -}}
{{- printf "%s" .Values.agent.controlPlaneMetrics.etcd.secret.name -}}
{{- else -}}
{{- $name := (include "splunk-otel-collector.fullname" .) -}}
{{- printf "%s-etcd" $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{/*
Create the name of the service account to use
*/}}
{{- define "splunk-otel-collector.serviceAccountName" -}}
    {{ default (include "splunk-otel-collector.fullname" .) .Values.serviceAccount.name }}
{{- end -}}

{{/*
Get Splunk ingest URL
*/}}
{{- define "splunk-otel-collector.o11yIngestUrl" -}}
{{- $realm := .Values.splunkObservability.realm }}
{{- .Values.splunkObservability.ingestUrl | default (printf "https://ingest.%s.observability.splunkcloud.com" $realm) }}
{{- end -}}

{{/*
Get Splunk API URL.
*/}}
{{- define "splunk-otel-collector.o11yApiUrl" -}}
{{- $realm := .Values.splunkObservability.realm }}
{{- .Values.splunkObservability.apiUrl | default (printf "https://api.%s.observability.splunkcloud.com" $realm) }}
{{- end -}}


{{/*
Create the opentelemetry collector image name.
*/}}
{{- define "splunk-otel-collector.image.otelcol" -}}
{{- printf "%s:%s" .Values.image.otelcol.repository (.Values.image.otelcol.tag | default .Chart.AppVersion) -}}
{{- end -}}

{{/*
Create the patch-log-dirs image name.
*/}}
{{- define "splunk-otel-collector.image.initPatchLogDirs" -}}
{{- printf "%s:%s" .Values.image.initPatchLogDirs.repository .Values.image.initPatchLogDirs.tag | trimSuffix ":" -}}
{{- end -}}

{{/*
Create the validateSecret image name.
*/}}
{{- define "splunk-otel-collector.image.validateSecret" -}}
{{- printf "%s:%s" .Values.image.validateSecret.repository .Values.image.validateSecret.tag | trimSuffix ":" -}}
{{- end -}}

{{/*
Create the OpAMP Bridge image name.
*/}}
{{- define "splunk-otel-collector.image.opampBridge" -}}
{{- printf "%s:%s" .Values.remoteManagement.opampBridge.image.repository .Values.remoteManagement.opampBridge.image.tag | trimSuffix ":" -}}
{{- end -}}

{{/*
Create a filter expression for multiline logs configuration.
*/}}
{{- define "splunk-otel-collector.newlineExpr" }}
{{- $expr := "" }}
{{- if .namespaceName }}
{{- $useRegexp := eq (toString .namespaceName.useRegexp | default "false") "true" }}
{{- $expr = cat "(resource[\"k8s.namespace.name\"])" (ternary "matches" "==" $useRegexp) (quote .namespaceName.value) "&&" }}
{{- end }}
{{- if .podName }}
{{- $useRegexp := eq (toString .podName.useRegexp | default "false") "true" }}
{{- $expr = cat $expr "(resource[\"k8s.pod.name\"])" (ternary "matches" "==" $useRegexp) (quote .podName.value) "&&" }}
{{- end }}
{{- if .containerName }}
{{- $useRegexp := eq (toString .containerName.useRegexp | default "false") "true" }}
{{- $expr = cat $expr "(resource[\"k8s.container.name\"])" (ternary "matches" "==" $useRegexp) (quote .containerName.value) "&&" }}
{{- end }}
{{- $expr | trimSuffix "&&" | trim }}
{{- end -}}

{{/*
Create an identifier for multiline logs configuration.
*/}}
{{- define "splunk-otel-collector.newlineKey" }}
{{- $key := "" }}
{{- if .namespaceName }}
{{- $key = printf "%s_" .namespaceName.value }}
{{- end }}
{{- if .podName }}
{{- $key = printf "%s%s_" $key .podName.value }}
{{- end }}
{{- if .containerName }}
{{- $key = printf "%s%s" $key .containerName.value }}
{{- end }}
{{- $key | trimSuffix "_" }}
{{- end -}}

{{/*
Common labels shared by all Kubernetes objects in this chart.
*/}}
{{- define "splunk-otel-collector.commonLabels" -}}
app.kubernetes.io/name: {{ include "splunk-otel-collector.name" . }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version | replace "+" "_" }}
app.kubernetes.io/managed-by: Helm
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end -}}

{{/*
The apiVersion for podDisruptionBudget policies.
*/}}
{{- define "splunk-otel-collector.PDB-apiVersion" -}}
{{- if .Capabilities.APIVersions.Has "policy/v1" -}}
{{- print "policy/v1" -}}
{{- else -}}
{{- print "policy/v1beta1" -}}
{{- end -}}
{{- end -}}

{{/*
The name of the gateway service.
*/}}
{{- define "splunk-otel-collector.gatewayServiceName" -}}
{{  (include "splunk-otel-collector.fullname" . ) | trunc 63 | trimSuffix "-" }}
{{- end -}}

{{/*
The name of the gateway headless service used for StatefulSet identity.
Truncating the base name to 54 characters to allow for the "-headless" suffix, which is 9 characters long, resulting in a total of 63 characters.
This guarantees that `-headless` is part of the name and not truncated, which is important for StatefulSet identity.
*/}}
{{- define "splunk-otel-collector.gatewayHeadlessServiceName" -}}
{{- $base := (include "splunk-otel-collector.gatewayServiceName" .) | trunc 54 | trimSuffix "-" -}}
{{ printf "%s-headless" $base | trunc 63 | trimSuffix "-" }}
{{- end -}}

{{/*
Render gateway service ports using the same filtering rules for all gateway services.
*/}}
{{- define "splunk-otel-collector.gatewayServicePorts" -}}
{{- range $key, $port := .Values.gateway.ports }}
{{- $metricsEnabled := and (eq (include "splunk-otel-collector.metricsEnabled" $) "true") (has "metrics" $port.enabled_for) }}
{{- $tracesEnabled := and (eq (include "splunk-otel-collector.tracesEnabled" $) "true") (has "traces" $port.enabled_for) }}
{{- $logsEnabled := and (eq (include "splunk-otel-collector.logsEnabled" $) "true") (has "logs" $port.enabled_for) }}
{{- $profilingEnabled := and (eq (include "splunk-otel-collector.profilingEnabled" $) "true") (has "profiling" $port.enabled_for) }}
{{- if or $metricsEnabled $tracesEnabled $logsEnabled $profilingEnabled }}
- name: {{ $key }}
  port: {{ $port.containerPort }}
  targetPort: {{ $key }}
  protocol: {{ $port.protocol }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
"clusterReceiverTruncatedName" for the eks/fargate cluster receiver statefulSet name accounting for 11 appended random chars
*/}}
{{- define "splunk-otel-collector.clusterReceiverTruncatedName" -}}
{{ printf "%s-k8s-cluster-receiver" ( include "splunk-otel-collector.fullname" . ) | trunc 52 | trimSuffix "-" }}
{{- end -}}

{{/*
"clusterReceiverServiceName" for the eks/fargate cluster receiver statefulSet headless service
*/}}
{{- define "splunk-otel-collector.clusterReceiverServiceName" -}}
{{ printf "%s-k8s-cluster-receiver" ( include "splunk-otel-collector.fullname" . ) | trunc 63 | trimSuffix "-" }}
{{- end -}}

{{/*
"clusterReceiverNodeDiscovererScript" for the eks/fargate cluster receiver statefulSet initContainer
*/}}
{{- define "splunk-otel-collector.clusterReceiverNodeDiscovererScript" -}}
{{ printf "%s-cr-node-discoverer-script" ( include "splunk-otel-collector.fullname" . ) | trunc 63 | trimSuffix "-" }}
{{- end -}}

{{/*
"o11yInfraMonEventsEnabled" helper defines whether Observability Infrastructure monitoring events are enabled
*/}}
{{- define "splunk-otel-collector.o11yInfraMonEventsEnabled" -}}
{{- if eq (toString .Values.clusterReceiver.k8sEventsEnabled) "<nil>" }}
{{- .Values.splunkObservability.infrastructureMonitoringEventsEnabled }}
{{- else }}
{{- .Values.clusterReceiver.k8sEventsEnabled }}
{{- end }}
{{- end -}}

{{/*
Determines whether the k8s events pipeline will be enabled in the k8s cluster receiver config
*/}}
{{- define "splunk-otel-collector.clusterReceiverEventsPipelineEnabled" -}}
{{- and .Values.clusterReceiver.eventsEnabled
        (or
          (eq (include "splunk-otel-collector.logsEnabled" .) "true")
          (eq (include "splunk-otel-collector.splunkO11yEventsEndpointEnabled" .) "true")) }}
{{- end -}}

{{/*
Whether object collection by k8s object receiver is enabled
*/}}
{{- define "splunk-otel-collector.objectsEnabled" -}}
{{- gt (len .Values.clusterReceiver.k8sObjects) 0 }}
{{- end -}}

{{/*
Determines whether the k8s object pipeline will be enabled in the k8s cluster receiver config
*/}}
{{- define "splunk-otel-collector.clusterReceiverObjectsPipelineEnabled" -}}
{{- and (eq (include "splunk-otel-collector.objectsEnabled" .) "true")
        (or
          (eq (include "splunk-otel-collector.logsEnabled" .) "true")
          (eq (include "splunk-otel-collector.splunkO11yEventsEndpointEnabled" .) "true")) }}
{{- end -}}

{{/*
Whether object collection by k8s object receiver or/and event collection by k8s event receiver is enabled
*/}}
{{- define "splunk-otel-collector.objectsOrEventsEnabled" -}}
{{- or .Values.clusterReceiver.eventsEnabled (eq (include "splunk-otel-collector.objectsEnabled" .) "true") -}}
{{- end -}}

{{/*
Whether sending to Splunk Observability v3/event endpoint is enabled
*/}}
{{- define "splunk-otel-collector.splunkO11yEventsEndpointEnabled" -}}
{{- and (eq (include "splunk-otel-collector.splunkO11yEnabled" .) "true") .Values.featureGates.sendK8sEventsToSplunkO11y -}}
{{- end -}}

{{/*
[EXPERIMENTAL] Whether the k8s entities pipeline is enabled.
Sends k8s_cluster receiver data to Splunk Observability v3/event endpoint via otlp_http.
*/}}
{{- define "splunk-otel-collector.k8sEntitiesEnabled" -}}
{{- and (eq (include "splunk-otel-collector.splunkO11yEnabled" .) "true") .Values.featureGates.enableK8sEntities -}}
{{- end -}}

{{/*
Whether the cluster receiver sends its data through the gateway (clusterReceiver.sendThroughGateway).
*/}}
{{- define "splunk-otel-collector.clusterReceiverThroughGateway" -}}
{{- and .Values.clusterReceiver.sendThroughGateway .Values.gateway.enabled (eq (include "splunk-otel-collector.clusterReceiverEnabled" .) "true") -}}
{{- end -}}

{{/*
Whether k8s property updates are sent as entity events (featureGates.useEntityEventsForK8sProperties).
*/}}
{{- define "splunk-otel-collector.k8sEntityEventsForPropertiesEnabled" -}}
{{- and (eq (include "splunk-otel-collector.o11yMetricsEnabled" .) "true") .Values.featureGates.useEntityEventsForK8sProperties -}}
{{- end -}}

{{/*
Build the collector feature gates string for cluster receiver.
*/}}
{{- define "splunk-otel-collector.clusterReceiverFeatureGates" -}}
{{- $gates := list -}}
{{- with .Values.clusterReceiver.featureGates -}}
{{- $gates = append $gates . -}}
{{- end -}}
{{- if and (eq (include "splunk-otel-collector.k8sEntityEventsForPropertiesEnabled" .) "true") (ne (include "splunk-otel-collector.clusterReceiverThroughGateway" .) "true") -}}
{{- $gates = append $gates "exporter.signalfx.consumeEntityEvents" -}}
{{- end -}}
{{- join "," $gates -}}
{{- end -}}

{{- define "splunk-otel-collector.enableK8sAttributeCacheSharing" -}}
{{- $sharingGate := "processor.k8sattributes.ShareProcessorBetweenPipelines" -}}
{{- $gates := list -}}
{{- range (splitList "," .) -}}
  {{- if and . (ne (trimAll "+-" .) $sharingGate) -}}
    {{- $gates = append $gates . -}}
  {{- end -}}
{{- end -}}
{{- join "," (append $gates $sharingGate) -}}
{{- end -}}

{{- define "splunk-otel-collector.agentFeatureGates" -}}
{{- if and (not .Values.gateway.enabled) (eq (include "splunk-otel-collector.profilingMetricsEnabled" .) "true") -}}
{{- include "splunk-otel-collector.enableK8sAttributeCacheSharing" (.Values.agent.featureGates | default "") -}}
{{- else -}}
{{- .Values.agent.featureGates -}}
{{- end -}}
{{- end -}}

{{/* Build the Collector feature gates string for the gateway. */}}
{{- define "splunk-otel-collector.gatewayFeatureGates" -}}
{{- $gates := list -}}
{{- with .Values.gateway.featureGates -}}
{{- $gates = append $gates . -}}
{{- end -}}
{{- if and (eq (include "splunk-otel-collector.k8sEntityEventsForPropertiesEnabled" .) "true") (eq (include "splunk-otel-collector.clusterReceiverThroughGateway" .) "true") -}}
{{- $gates = append $gates "exporter.signalfx.consumeEntityEvents" -}}
{{- end -}}
{{- if eq (include "splunk-otel-collector.profilingMetricsEnabled" .) "true" -}}
{{- include "splunk-otel-collector.enableK8sAttributeCacheSharing" (join "," $gates) -}}
{{- else -}}
{{- join "," $gates -}}
{{- end -}}
{{- end -}}

{{/*
Whether clusterReceiver should be enabled
*/}}
{{- define "splunk-otel-collector.clusterReceiverEnabled" -}}
{{- and .Values.clusterReceiver.enabled (or (eq (include "splunk-otel-collector.metricsEnabled" .) "true") (eq (include "splunk-otel-collector.objectsOrEventsEnabled" .) "true") (eq (include "splunk-otel-collector.k8sEntitiesEnabled" .) "true")) -}}
{{- end -}}


{{/*
Build the securityContext for Linux and Windows
*/}}
{{- define "splunk-otel-collector.securityContext" -}}
{{- if .isWindows }}
{{- $_ := unset .securityContext "runAsUser" }}
{{- $_ := unset .securityContext "fsGroup" }}
{{- $_ := unset .securityContext "fsGroupChangePolicy" }}
{{- if and (.setRunAsUser) (not (hasKey .securityContext "windowsOptions"))}}
{{- $_ := set .securityContext "windowsOptions" dict }}
{{- end }}
{{- if and (.setRunAsUser) (not (hasKey .securityContext.windowsOptions "runAsUserName")) }}
{{- $_ := set .securityContext.windowsOptions "runAsUserName" "ContainerAdministrator"}}
{{- end }}
{{- else }}
{{- if and (eq (toString .securityContext.runAsUser) "<nil>") (.setRunAsUser) }}
{{- $_ := set .securityContext "runAsUser" 0 }}
{{- end }}
{{- end }}
{{- if .securityContext }}
{{- toYaml .securityContext }}
{{- end }}
{{- end -}}

{{/*
Build a pod securityContext for Linux and Windows.
*/}}
{{- define "splunk-otel-collector.podSecurityContext" -}}
{{- $podSecurityContext := deepCopy (.podSecurityContext | default dict) -}}
{{- include "splunk-otel-collector.securityContext" (dict "isWindows" .isWindows "securityContext" $podSecurityContext) }}
{{- end -}}

{{/*
Whether the clusterName configuration option is optional
*/}}
{{- define "splunk-otel-collector.clusterNameOptional" -}}
{{- or (hasPrefix "gke" .Values.distribution) (eq (include "splunk-otel-collector.isNonFargateEKS" .) "true") (eq .Values.distribution "openshift") }}
{{- end -}}

{{/*
Whether the helm chart should detect the cluster name automatically
*/}}
{{- define "splunk-otel-collector.autoDetectClusterName" -}}
{{- and (eq (include "splunk-otel-collector.clusterNameOptional" .) "true") (not .Values.clusterName) }}
{{- end -}}

{{/*
Helper used to define a namespace.
- Returns namespace from a release
- If namespaceOverride value is filled in it will replace the namespace
*/}}
{{- define "splunk-otel-collector.namespace" -}}
  {{- default .Release.Namespace .Values.namespaceOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Returns true if the distribution is eks but not eks/fargate.
*/}}
{{- define "splunk-otel-collector.isNonFargateEKS" -}}
{{- and (hasPrefix "eks" .Values.distribution) (ne .Values.distribution "eks/fargate") -}}
{{- end -}}

{{/*
Identifies K8s cluster running on AWS but not EKS.
Returns true if the cloud provider is aws and the distribution is not EKS-based.
Examples: Vanilla K8s on AWS EC2, OpenShift on AWS (ROSA)
*/}}
{{- define "splunk-otel-collector.isNonEKSonAWS" -}}
{{- and (eq .Values.cloudProvider "aws") (not (hasPrefix "eks" .Values.distribution)) -}}
{{- end -}}

{{/*
Determine if hostNetwork should be enabled.
If distribution is eks/auto-mode and hostNetwork is not explicitly set, it will be enabled.
*/}}
{{- define "splunk-otel-collector.clusterReceiverHostNetworkEnabled" -}}
{{- if eq (toString .Values.clusterReceiver.hostNetwork) "<nil>" }}
  {{- eq .Values.distribution "eks/auto-mode" }}
{{- else }}
  {{- .Values.clusterReceiver.hostNetwork }}
{{- end -}}
{{- end -}}

{{/*
  Helper to get the effective service config for a component (e.g., gateway, agent).
  If .Values.service is not an empty map, use it for backward compatibility.
  Otherwise, use the nested service config (e.g., .Values.gateway.service).
  Usage: {{ include "splunk-otel-collector.getServiceConfig" (dict "context" . "svc" .Values.gateway.service) | fromYaml }}
*/}}
{{- define "splunk-otel-collector.getServiceConfig" -}}
{{- $svc := .svc -}}
{{- $values := .context.Values }}
{{- $useOldService := and (hasKey $values "service") (gt (len $values.service) 0) }}
{{- toYaml (ternary $values.service $svc $useOldService) -}}
{{- end -}}

{{/*
Return the journald directory path based on useHostJournalctl value.
If useHostJournalctl is true, concatenate root_path and directory.
Otherwise, return directory only.
*/}}
{{- define "splunk-otel-collector.journaldDirectory" -}}
{{- if .Values.logsCollection.journald.useHostJournalctl -}}
  {{- printf "%s%s" .Values.logsCollection.journald.root_path .Values.logsCollection.journald.directory -}}
{{- else -}}
  {{- .Values.logsCollection.journald.directory -}}
{{- end -}}
{{- end -}}

{{/*
Fail if a collector config override uses deprecated component names.
Checks exporter/processor/receiver definitions and pipeline references.

To add a new deprecation, add an entry to $depExporters, $depProcessors, or $depReceivers.

Usage:
  include "splunk-otel-collector.failOnDeprecatedNames" (dict "config" .Values.agent.config "source" "agent.config")
*/}}
{{- define "splunk-otel-collector.failOnDeprecatedNames" -}}
{{- if .config -}}
{{- $source := .source -}}
{{- $depExporters := dict "otlp" "otlp_grpc" "otlphttp" "otlp_http" -}}
{{- $depProcessors := dict "k8sattributes" "k8s_attributes" "resourcedetection" "resource_detection" -}}
{{- $depReceivers := dict "filelog" "file_log" "hostmetrics" "host_metrics" "k8sobjects" "k8s_objects" "kubeletstats" "kubelet_stats" -}}
{{- range $key, $_ := (dig "exporters" (dict) .config) -}}
  {{- range $old, $new := $depExporters -}}
    {{- if or (eq $key $old) (hasPrefix (printf "%s/" $old) $key) -}}
      {{- fail (printf "%s.exporters.%s: \"%s\" has been renamed to \"%s\". Please update your custom configuration." $source $key $old $new) -}}
    {{- end -}}
  {{- end -}}
{{- end -}}
{{- range $key, $_ := (dig "processors" (dict) .config) -}}
  {{- range $old, $new := $depProcessors -}}
    {{- if or (eq $key $old) (hasPrefix (printf "%s/" $old) $key) -}}
      {{- fail (printf "%s.processors.%s: \"%s\" has been renamed to \"%s\". Please update your custom configuration." $source $key $old $new) -}}
    {{- end -}}
  {{- end -}}
{{- end -}}
{{- range $key, $_ := (dig "receivers" (dict) .config) -}}
  {{- range $old, $new := $depReceivers -}}
    {{- if or (eq $key $old) (hasPrefix (printf "%s/" $old) $key) -}}
      {{- fail (printf "%s.receivers.%s: \"%s\" has been renamed to \"%s\". Please update your custom configuration." $source $key $old $new) -}}
    {{- end -}}
  {{- end -}}
{{- end -}}
{{- range $pname, $p := (dig "service" "pipelines" (dict) .config) -}}
  {{- if $p -}}
  {{- range $item := (dig "exporters" (list) $p) -}}
    {{- range $old, $new := $depExporters -}}
      {{- if or (eq $item $old) (hasPrefix (printf "%s/" $old) $item) -}}
        {{- fail (printf "%s.service.pipelines.%s.exporters references \"%s\": \"%s\" has been renamed to \"%s\". Please update your custom configuration." $source $pname $item $old $new) -}}
      {{- end -}}
    {{- end -}}
  {{- end -}}
  {{- range $item := (dig "processors" (list) $p) -}}
    {{- range $old, $new := $depProcessors -}}
      {{- if or (eq $item $old) (hasPrefix (printf "%s/" $old) $item) -}}
        {{- fail (printf "%s.service.pipelines.%s.processors references \"%s\": \"%s\" has been renamed to \"%s\". Please update your custom configuration." $source $pname $item $old $new) -}}
      {{- end -}}
    {{- end -}}
  {{- end -}}
    {{- range $item := (dig "receivers" (list) $p) -}}
    {{- range $old, $new := $depReceivers -}}
      {{- if or (eq $item $old) (hasPrefix (printf "%s/" $old) $item) -}}
        {{- fail (printf "%s.service.pipelines.%s.receivers references \"%s\": \"%s\" has been renamed to \"%s\". Please update your custom configuration." $source $pname $item $old $new) -}}
      {{- end -}}
    {{- end -}}
  {{- end -}}
  {{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Create the target allocator endpoint to match subchart's naming logic
*/}}
{{- define "splunk-otel-collector.targetAllocatorFullname" -}}
{{- if .Values.targetallocator.fullnameOverride -}}
{{- .Values.targetallocator.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default "targetallocator" .Values.targetallocator.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Whether Database Monitoring routing should render. Independent of any one receiver so other
database receivers can use it.
*/}}
{{- define "splunk-otel-collector.dbMonitoringEnabled" -}}
{{- .Values.splunkObservability.dbMonitoringEnabled | default false -}}
{{- end -}}

{{/*
Instrumentation scope that marks a record as Database Monitoring data. Matched by the
routing connector in both the agent and gateway configs.
*/}}
{{- define "splunk-otel-collector.dbMonitoringScope" -}}
github.com/signalfx/splunk-otel-db2
{{- end -}}

{{- define "splunk-otel-collector.validateDbMonitoring" -}}
{{- if eq (include "splunk-otel-collector.dbMonitoringEnabled" .) "true" -}}
{{- if ne (include "splunk-otel-collector.splunkO11yEnabled" .) "true" -}}
{{- fail "splunkObservability.dbMonitoringEnabled requires Splunk Observability Cloud: set splunkObservability.realm and splunkObservability.accessToken. Database Monitoring has no Splunk Platform destination." -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
The db2 subchart rebuilds the Collector address from the release and chart names. Helm only
passes a parent's values down through `global`, so it cannot see these overrides and would
derive a Service name this release never creates.
*/}}
{{- define "splunk-otel-collector.validateDb2Derivation" -}}
{{- $db2 := .Values.db2 | default dict -}}
{{- if dig "enabled" false $db2 -}}
{{- $otlp := dig "otlp" dict $db2 | default dict -}}
{{- if not (dig "endpoint" "" $otlp) -}}
{{- $collectorNs := lower (include "splunk-otel-collector.namespace" .) -}}
{{- /*
The subchart derives the address of whichever Collector collectorTarget names, but cannot
see whether this release deploys it: gateway.enabled and agent.enabled are parent top-level
values.
*/ -}}
{{- $target := dig "collectorTarget" "gateway" $otlp -}}
{{- if and (eq $target "gateway") (not .Values.gateway.enabled) -}}
{{- fail "db2.otlp.collectorTarget is \"gateway\", but gateway.enabled is false, so that Service is never created. Enable the gateway, or set db2.otlp.collectorTarget: agent." -}}
{{- end -}}
{{- if and (eq $target "agent") (not .Values.agent.enabled) -}}
{{- fail "db2.otlp.collectorTarget is \"agent\", but agent.enabled is false, so that Service is never created. Enable the agent, or set db2.otlp.collectorTarget: gateway." -}}
{{- end -}}
{{- if or .Values.nameOverride .Values.fullnameOverride -}}
{{- fail (printf "db2.enabled cannot derive the Collector address while nameOverride or fullnameOverride is set. Set db2.otlp.endpoint explicitly -- this release's gateway is %s.%s.svc.cluster.local:4317." (lower (include "splunk-otel-collector.fullname" .)) $collectorNs) -}}
{{- end -}}
{{- $derivedNs := lower (dig "collectorNamespace" "" $otlp | default (lower .Release.Namespace)) -}}
{{- if ne $derivedNs $collectorNs -}}
{{- fail (printf "db2 would derive the Collector in namespace %q, but it runs in %q. Set db2.otlp.collectorNamespace: %s." $derivedNs $collectorNs $collectorNs) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
