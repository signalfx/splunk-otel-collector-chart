{{/*
Config for the optional standalone collector
The values can be overridden in .Values.gateway.config
*/}}
{{- define "splunk-otel-collector.gatewayConfig" -}}
{{- $useEntityEventsForK8sProperties := eq (include "splunk-otel-collector.k8sEntityEventsForPropertiesEnabled" .) "true" -}}
{{- $k8sEntitiesEnabled := eq (include "splunk-otel-collector.k8sEntitiesEnabled" .) "true" -}}
{{- $clusterReceiverEntityEvents := and (eq (include "splunk-otel-collector.clusterReceiverThroughGateway" .) "true") (or $useEntityEventsForK8sProperties $k8sEntitiesEnabled) -}}
{{- $logsPipelineEnabled := (or (eq (include "splunk-otel-collector.logsEnabled" .) "true") (eq (include "splunk-otel-collector.profilingEnabled" .) "true") (.Values.splunkObservability.secureAppEnabled)) -}}
{{- $routeLogs := and (eq (include "splunk-otel-collector.splunkO11yEnabled" .) "true") (or $logsPipelineEnabled $clusterReceiverEntityEvents (eq (include "splunk-otel-collector.dbMonitoringEnabled" .) "true")) -}}
{{- $enrichProfilingMetrics := eq (include "splunk-otel-collector.profilingMetricsEnabled" .) "true" -}}
{{- $splitPlatformLogs := eq (include "splunk-otel-collector.platformSckLogsEnabled" .) "true" -}}
{{- $preserveMetricContainerID := and $enrichProfilingMetrics (eq (include "splunk-otel-collector.hasCustomContainerID" .) "true") -}}
{{- $metricsCustomAttributes := list -}}
{{- range .Values.extraAttributes.custom -}}
  {{- if ne .name "container.id" -}}
    {{- $metricsCustomAttributes = append $metricsCustomAttributes . -}}
  {{- end -}}
{{- end -}}
extensions:
  {{- include "splunk-otel-collector.opampExtension" (merge (dict "forceDirectEndpoint" true) .) | nindent 2 }}
  {{- include "splunk-otel-collector.o11yOpAmpHttpForwarderExtension" (merge (dict "forceDirectEndpoint" true "tokenPassthrough" .Values.gateway.tokenPassthrough) .) | nindent 2 }}
  health_check:
    endpoint: 0.0.0.0:13133
  {{- if (eq (include "splunk-otel-collector.splunkO11yEnabled" .) "true") }}
  http_forwarder:
    egress:
      endpoint: {{ include "splunk-otel-collector.o11yApiUrl" . }}
  http_forwarder/o11y_ingest:
    ingress:
      endpoint: 0.0.0.0:9943
      include_metadata: {{ .Values.gateway.tokenPassthrough }}
    egress:
      endpoint: {{ include "splunk-otel-collector.o11yIngestUrl" . }}
      auth:
        authenticator: headers_setter
  {{- end }}


  zpages:

  {{- if (eq (include "splunk-otel-collector.splunkO11yEnabled" .) "true") }}
  headers_setter:
    headers:
      - action: upsert
        key: X-SF-TOKEN
        from_context: X-SF-TOKEN
        default_value: "{{ include "splunk-otel-collector.splunkObservabilityAccessToken" . }}"
  {{- end }}

receivers:
  {{- include "splunk-otel-collector.traceReceivers" . | nindent 2 }}

  otlp:
    protocols:
      grpc:
        endpoint: 0.0.0.0:4317
        include_metadata: {{ .Values.gateway.tokenPassthrough }}
      http:
        # https://github.com/open-telemetry/opentelemetry-collector/blob/9d3a8a4608a7dbd9f787867226a78356ace9b5e4/receiver/otlpreceiver/otlp.go#L140-L152
        endpoint: 0.0.0.0:4318
        include_metadata: {{ .Values.gateway.tokenPassthrough }}

  # Prometheus receiver scraping metrics from the pod itself
  {{- include "splunk-otel-collector.prometheusInternalMetrics" (dict "receiver" "collector" "collectionInterval" .Values.defaultCollectionInterval) | nindent 2}}

# By default k8s_attributes, memory_limiter and batch processors enabled.
processors:
  {{- include "splunk-otel-collector.k8sAttributesProcessor" . | nindent 2 }}

  {{- if $enrichProfilingMetrics }}
  {{- include "splunk-otel-collector.profilingMetricsProcessor" . | nindent 2 }}
  {{- end }}

  {{- if (eq (include "splunk-otel-collector.platformMetricsEnabled" $) "true") }}
  {{- include "splunk-otel-collector.k8sAttributesSplunkPlatformMetrics" . | nindent 2 }}
    filter:
      node_from_env_var: K8S_NODE_NAME
  {{- if or .Values.splunkPlatform.metricsSourcetype .Values.splunkPlatform.sourcetype }}
  {{- include "splunk-otel-collector.resourceMetricsProcessor" . | nindent 2 }}
  {{- end }}
  {{- end }}

  {{- include "splunk-otel-collector.resourceLogsProcessor" . | nindent 2 }}
  {{- if $splitPlatformLogs }}
  {{- include "splunk-otel-collector.platformSckLogsProcessor" . | nindent 2 }}
  {{- end }}
  {{- if (eq (include "splunk-otel-collector.platformLogsViaOtlpEnabled" .) "true") }}
  {{- include "splunk-otel-collector.otlpPlatformLogsResourceProcessor" . | nindent 2 }}
  {{- end }}
  {{- if .Values.autodetect.istio }}
  {{- include "splunk-otel-collector.transformLogsProcessor" . | nindent 2 }}
  {{- end }}
  {{- include "splunk-otel-collector.filterLogsProcessors" . | nindent 2 }}

  {{- include "splunk-otel-collector.otelMemoryLimiterConfig" . | nindent 2 }}

  batch:
    metadata_keys:
      - X-SF-Token

  {{- include "splunk-otel-collector.resourceDetectionProcessor" . | nindent 2 }}
  {{- if eq (include "splunk-otel-collector.autoDetectClusterName" .) "true" }}
  {{- include "splunk-otel-collector.resourceDetectionProcessorKubernetesClusterName" . | nindent 2 }}
  {{- end }}

  # It's important to put this processor after resource_detection to make sure that
  # k8s.name.cluster attribute is always set to "{{ .Values.clusterName }}" when
  # it's declared.
  resource/add_cluster_name:
    attributes:
      - action: upsert
        value: {{ .Values.clusterName }}
        key: k8s.cluster.name

  {{- if .Values.extraAttributes.custom }}
  resource/add_custom_attrs:
    {{- include "splunk-otel-collector.gatewayCustomResourceAttributes" .Values.extraAttributes.custom | nindent 4 }}
  {{- end }}
  {{- if and $preserveMetricContainerID $metricsCustomAttributes }}
  resource/profiling_metrics:
    {{- include "splunk-otel-collector.gatewayCustomResourceAttributes" $metricsCustomAttributes | nindent 4 }}
  {{- end }}

  {{- if .Values.environment }}
  resource/add_environment:
    attributes:
      - action: insert
        value: {{ .Values.environment }}
        key: deployment.environment.name
  {{- end }}

  {{- include "splunk-otel-collector.logsToMetricsGatewayProcessors" . | nindent 2 }}

exporters:
  {{- if (eq (include "splunk-otel-collector.splunkO11yEnabled" .) "true") }}
  signalfx:
    ingest_url: {{ include "splunk-otel-collector.o11yIngestUrl" . }}
    api_url: {{ include "splunk-otel-collector.o11yApiUrl" . }}
    access_token: {{ include "splunk-otel-collector.splunkObservabilityAccessToken" . }}
    sending_queue:
      num_consumers: 32
  # To send entities (applicable only if discovery mode is enabled)
  otlp_http/entities:
    logs_endpoint: {{ include "splunk-otel-collector.o11yIngestUrl" . }}/v3/event
    auth:
      authenticator: headers_setter
  {{- if eq (include "splunk-otel-collector.dbMonitoringEnabled" .) "true" }}
  otlp_http/dbmon:
    logs_endpoint: {{ include "splunk-otel-collector.o11yIngestUrl" . }}/v3/event
    auth:
      authenticator: headers_setter
    headers:
      "X-Splunk-Instrumentation-Library": dbmon
  {{- end }}
  {{- if .Values.splunkObservability.secureAppEnabled }}
  otlp_http/secureapp:
    logs_endpoint: {{ include "splunk-otel-collector.o11yIngestUrl" . }}/v3/event
    headers:
      "X-SF-TOKEN": "{{ include "splunk-otel-collector.splunkObservabilityAccessToken" . }}"
      "X-Splunk-Instrumentation-Library": secureapp
  {{- end }}
  {{- end }}

  {{- if (eq (include "splunk-otel-collector.o11yTracesEnabled" .) "true") }}
  {{- include "splunk-otel-collector.otlpHttpExporter" . | nindent 2 }}
    sending_queue:
      num_consumers: 32
  {{- end }}

  {{- if (eq (include "splunk-otel-collector.o11yProfilingEnabled" .) "true") }}
  splunk_hec/o11y:
    endpoint: {{ include "splunk-otel-collector.o11yIngestUrl" . }}/v1/log
    token: "{{ include "splunk-otel-collector.splunkObservabilityAccessToken" . }}"
    log_data_enabled: false
    profiling_data_enabled: {{ .Values.splunkObservability.profilingEnabled }}
    sending_queue:
      num_consumers: 32
  {{- end }}

  {{- if (eq (include "splunk-otel-collector.platformLogsViaOtlpEnabled" .) "true") }}
  {{- include "splunk-otel-collector.otlpPlatformLogsExporter" . | nindent 2 }}
  {{- else if (eq (include "splunk-otel-collector.platformLogsEnabled" .) "true") }}
  {{- include "splunk-otel-collector.splunkPlatformLogsExporter" . | nindent 2 }}
  {{- end }}

  {{- if (eq (include "splunk-otel-collector.platformMetricsEnabled" .) "true") }}
  {{- include "splunk-otel-collector.splunkPlatformMetricsExporter" . | nindent 2 }}
  {{- end }}

  {{- if (eq (include "splunk-otel-collector.platformTracesEnabled" .) "true") }}
  {{- include "splunk-otel-collector.splunkPlatformTracesExporter" . | nindent 2 }}
  {{- end }}

{{- if or $routeLogs $enrichProfilingMetrics $splitPlatformLogs }}
connectors:
  {{- if $splitPlatformLogs }}
  forward/platform_sck_logs: {}
  {{- end }}
  {{- if $enrichProfilingMetrics }}
  {{- include "splunk-otel-collector.profilingMetricsConnectors" . | nindent 2 }}
  {{- end }}
  {{- if $routeLogs }}
  # Routing connector to separate entity events from regular logs
  routing/logs:
    {{- /* Must mirror the default logs pipeline's own guard, or unrouted logs go nowhere. */}}
    {{- if $logsPipelineEnabled }}
    default_pipelines: [logs]
    {{- else }}
    default_pipelines: []
    {{- end }}
    table:
      {{- if eq (include "splunk-otel-collector.dbMonitoringEnabled" .) "true" }}
      # Matched before the entity route: query events are not entity-marked, so the default
      # route would otherwise send query text to the ordinary logs destination.
      - context: log
        condition: instrumentation_scope.name == "{{ include "splunk-otel-collector.dbMonitoringScope" . }}"
        pipelines: [logs/dbmon]
      {{- end }}
      {{- if $clusterReceiverEntityEvents }}
      # k8s entity events sent by the cluster receiver
      - context: resource
        condition: otelcol.grpc.metadata["x-splunk-instrumentation-library"][0] == "k8sentities"
        pipelines:
          {{- if $useEntityEventsForK8sProperties }}
          - logs/k8s_entities
          {{- end }}
          {{- if $k8sEntitiesEnabled }}
          - logs/entities
          {{- end }}
      {{- end }}
      - context: log
        condition: instrumentation_scope.attributes["otel.entity.event_as_log"] == true
        pipelines: [logs/entities]
      {{- if .Values.splunkObservability.secureAppEnabled }}
      - context: log
        condition: instrumentation_scope.name == "secureapp"
        pipelines: [logs/secureapp]
      {{- end }}
  {{- end }}
{{- end }}

service:
  telemetry:
    resource:
      attributes:
        - name: service.name
          value: otel-collector
        - name: otelcol.service.mode
          value: gateway
        {{- if .Values.environment }}
        - name: deployment.environment.name
          value: {{ .Values.environment }}
        {{- end }}
        - name: k8s.node.name
          value: "${K8S_NODE_NAME}"
        - name: k8s.pod.name
          value: "${K8S_POD_NAME}"
        - name: k8s.pod.uid
          value: "${K8S_POD_UID}"
        - name: k8s.namespace.name
          value: "${K8S_NAMESPACE}"
        {{- if .Values.clusterName }}
        - name: k8s.cluster.name
          value: {{ .Values.clusterName }}
        {{- end }}
        {{- if (eq (include "splunk-otel-collector.platformMetricsEnabled" $) "true") }}
        {{- $splunkSourcetype := .Values.splunkPlatform.metricsSourcetype | default .Values.splunkPlatform.sourcetype }}
        {{- if $splunkSourcetype }}
        - name: com.splunk.sourcetype
          value: {{ $splunkSourcetype | quote }}
        {{- end }}
        {{- end }}
    metrics:
      readers:
        - pull:
            exporter:
              prometheus:
                host: localhost
                port: 8889
                without_scope_info: true
                without_units: true
                without_type_suffix: true
  extensions:
    - health_check
    - zpages
    {{- if (eq (include "splunk-otel-collector.splunkO11yEnabled" .) "true") }}
    - headers_setter
    - http_forwarder
    {{- end }}
    {{- if (eq (include "splunk-otel-collector.directO11yOpampEnabled" .) "true") }}
    - http_forwarder/opamp_splunk_o11y
    - http_forwarder/o11y_ingest
    - opamp/splunk_o11y
    {{- end }}

  # The default pipelines should not need to be changed. You can add any custom pipeline instead.
  # In order to disable a default pipeline just set it to `null` in gateway.config overrides.
  pipelines:
    {{- if (eq (include "splunk-otel-collector.tracesEnabled" $) "true") }}
    # default traces pipeline
    traces:
      receivers: [otlp, jaeger, zipkin]
      processors:
        - memory_limiter
        - k8s_attributes
        - batch
        {{- if eq (include "splunk-otel-collector.autoDetectClusterName" .) "true" }}
        - resource_detection/k8s_cluster_name
        {{- end }}
        {{- if .Values.clusterName }}
        - resource/add_cluster_name
        {{- end }}
        {{- if .Values.extraAttributes.custom }}
        - resource/add_custom_attrs
        {{- end }}
        {{- if .Values.environment }}
        - resource/add_environment
        {{- end }}
      exporters:
        {{- if (eq (include "splunk-otel-collector.o11yTracesEnabled" .) "true") }}
        - otlp_http
        {{- end }}
        {{- if (eq (include "splunk-otel-collector.platformTracesEnabled" .) "true") }}
        - splunk_hec/platform_traces
        {{- end }}
    {{- end }}

    {{- if (eq (include "splunk-otel-collector.metricsEnabled" .) "true") }}
    {{- if $enrichProfilingMetrics }}
    {{- include "splunk-otel-collector.profilingMetricsPipelines" . | nindent 4 }}
    {{- end }}
    # default metrics pipeline
    metrics:
      {{- if $enrichProfilingMetrics }}
      receivers: [forward/profiling_metrics, routing/profiling_metrics]
      {{- else }}
      receivers: [otlp]
      {{- end }}
      processors:
        - memory_limiter
        - batch
        {{- if eq (include "splunk-otel-collector.autoDetectClusterName" .) "true" }}
        - resource_detection/k8s_cluster_name
        {{- end }}
        {{- if .Values.clusterName }}
        - resource/add_cluster_name
        {{- end }}
        {{- if and $preserveMetricContainerID $metricsCustomAttributes }}
        - resource/profiling_metrics
        {{- else if and (not $preserveMetricContainerID) .Values.extraAttributes.custom }}
        - resource/add_custom_attrs
        {{- end }}
        {{/*
        The attribute `deployment.environment.name` is not being set on metrics sent to Splunk Observability because it's already synced as the `sf_environment` property.
        More details: https://github.com/open-telemetry/opentelemetry-collector-contrib/tree/main/exporter/signalfxexporter#traces-configuration-correlation-only
        */}}
        {{- if (and .Values.splunkPlatform.metricsEnabled .Values.environment) }}
        - resource/add_environment
        {{- end }}
        {{- if (eq (include "splunk-otel-collector.platformMetricsEnabled" $) "true") }}
        - k8s_attributes/metrics
        {{- if or .Values.splunkPlatform.metricsSourcetype .Values.splunkPlatform.sourcetype }}
        - resource/metrics
        {{- end }}
        {{- end }}
        {{- include "splunk-otel-collector.logsToMetricsGatewayMetricProcessors" . | nindent 8 }}
      exporters:
        {{- if (eq (include "splunk-otel-collector.o11yMetricsEnabled" .) "true") }}
        - signalfx
        {{- end }}
        {{- if (eq (include "splunk-otel-collector.platformMetricsEnabled" .) "true") }}
        - splunk_hec/platform_metrics
        {{- end }}
    {{- end }}

    {{- if (eq (include "splunk-otel-collector.splunkO11yEnabled" .) "true") }}
    # entity events
    logs/entities:
      receivers:
        {{- if $routeLogs }}
        - routing/logs
        {{- else }}
        - otlp
        {{- end }}
      processors: [memory_limiter, batch]
      exporters: [otlp_http/entities]
    {{- if eq (include "splunk-otel-collector.dbMonitoringEnabled" .) "true" }}
    # Db2 query events
    logs/dbmon:
      receivers:
        - routing/logs
      processors:
        - memory_limiter
        {{- if eq (include "splunk-otel-collector.autoDetectClusterName" .) "true" }}
        - resource_detection/k8s_cluster_name
        {{- end }}
        {{- if .Values.clusterName }}
        - resource/add_cluster_name
        {{- end }}
        - batch
      exporters: [otlp_http/dbmon]
    {{- end }}
    {{- if and $clusterReceiverEntityEvents $useEntityEventsForK8sProperties }}
    # k8s entity events from the cluster receiver converted to property updates
    logs/k8s_entities:
      receivers: [routing/logs]
      processors: [memory_limiter, batch]
      exporters: [signalfx]
    {{- end }}
    {{- if .Values.splunkObservability.secureAppEnabled }}
    # secureapp events
    logs/secureapp:
      receivers:
        - routing/logs
      processors:
        - memory_limiter
        - k8s_attributes
        {{- if eq (include "splunk-otel-collector.autoDetectClusterName" .) "true" }}
        - resource_detection/k8s_cluster_name
        {{- end }}
        {{- if .Values.clusterName }}
        - resource/add_cluster_name
        {{- end }}
        - batch
      exporters: [otlp_http/secureapp]
    {{- end }}
    {{- end }}
    {{- if $routeLogs }}
    logs/split:
      receivers: [otlp]
      exporters: [routing/logs]
    {{- end }}
    {{- if $logsPipelineEnabled }}
    # default logs + profiling data pipeline
    logs:
      receivers:
        {{- if (eq (include "splunk-otel-collector.splunkO11yEnabled" .) "true") }}
        - routing/logs
        {{- else }}
        - otlp
        {{- end }}
      processors:
        - memory_limiter
        - k8s_attributes
        - filter/logs
        - batch
        {{- if .Values.autodetect.istio }}
        - transform/istio_service_name
        {{- end }}
        - resource/logs
        {{- if (eq (include "splunk-otel-collector.platformLogsViaOtlpEnabled" .) "true") }}
        - resource/otlp_platform_logs
        {{- end }}
      exporters:
        {{- if (eq (include "splunk-otel-collector.o11yProfilingEnabled" .) "true") }}
        - splunk_hec/o11y
        {{- end }}
        {{- if $splitPlatformLogs }}
        - forward/platform_sck_logs
        {{- else if (eq (include "splunk-otel-collector.platformLogsViaOtlpEnabled" .) "true") }}
        - {{ include "splunk-otel-collector.otlpPlatformLogsExporterName" . }}
        {{- else if (eq (include "splunk-otel-collector.platformLogsEnabled" .) "true") }}
        - splunk_hec/platform_logs
        {{- end }}
    {{- end }}
    {{- if $splitPlatformLogs }}
    {{- include "splunk-otel-collector.platformSckLogsPipeline" . | nindent 4 }}
    {{- end }}

    {{- if or (eq (include "splunk-otel-collector.splunkO11yEnabled" $) "true") (eq (include "splunk-otel-collector.platformMetricsEnabled" $) "true") }}
    # Pipeline for metrics collected about the collector pod itself.
    metrics/collector:
      receivers: [prometheus/collector]
      processors:
        - memory_limiter
        - batch
        - resource_detection
        {{- if (eq (include "splunk-otel-collector.platformMetricsEnabled" $) "true") }}
        - k8s_attributes/metrics
        {{- end }}
      exporters:
        {{- if (eq (include "splunk-otel-collector.splunkO11yEnabled" .) "true") }}
        - signalfx
        {{- end }}
        {{- if (eq (include "splunk-otel-collector.platformMetricsEnabled" $) "true") }}
        - splunk_hec/platform_metrics
        {{- end }}
    {{- end }}
{{- end }}

{{- define "splunk-otel-collector.gatewayCustomResourceAttributes" -}}
attributes:
  {{- range . }}
  - action: upsert
    value: {{ .value }}
    key: {{ .name }}
  {{- end }}
{{- end }}
