{{/*
Common config for the otel-collector memory_limiter processor
*/}}
{{- define "splunk-otel-collector.otelMemoryLimiterConfig" -}}
memory_limiter:
  # check_interval is the time between measurements of memory usage.
  check_interval: 2s
  # By default limit_mib is set to 90% of container memory limit
  {{- if .Values.featureGates.useMemoryLimitPercentage }}
  limit_percentage: 90
  {{- else }}
  limit_mib: ${SPLUNK_MEMORY_LIMIT_MIB}
  {{- end }}
{{- end }}

{{/*
Common config for the otel-collector otlp_http exporter
*/}}
{{- define "splunk-otel-collector.otlpHttpExporter" -}}
{{- if (eq (include "splunk-otel-collector.tracesEnabled" .) "true") }}
otlp_http:
  metrics_endpoint: {{ include "splunk-otel-collector.o11yIngestUrl" . }}/v2/datapoint/otlp
  traces_endpoint: {{ include "splunk-otel-collector.o11yIngestUrl" . }}/v2/trace/otlp
  auth:
    authenticator: headers_setter
{{- end }}
{{- end }}

{{/*
Common config for the otel-collector traces receivers
*/}}
{{- define "splunk-otel-collector.traceReceivers" -}}
{{- if (eq (include "splunk-otel-collector.tracesEnabled" .) "true") }}
jaeger:
  protocols:
    thrift_http:
      endpoint: 0.0.0.0:14268
    grpc:
      endpoint: 0.0.0.0:14250
zipkin:
  endpoint: 0.0.0.0:9411
{{- end }}
{{- end }}

{{/*
Filter Attributes Function
*/}}
{{- define "splunk-otel-collector.filterAttr" -}}
{{- if .Values.logsCollection.containers.useSplunkIncludeAnnotation -}}
splunk.com/include
{{- else -}}
splunk.com/exclude
{{- end }}
{{- end }}

{{/*
Common config for resource_detection processor
*/}}
{{- define "splunk-otel-collector.resourceDetectionProcessor" -}}
resource_detection:
  detectors:
    # Note: Kubernetes distro detectors need to come first so they set the proper cloud.platform
    # before it gets set later by the cloud provider detector.
    - env
    {{- if eq .Values.distribution "openshift" }}
    - openshift
    {{- else if eq .Values.distribution "aks" }}
    - aks
    {{- else if or (hasPrefix "gke" .Values.distribution) (eq .Values.cloudProvider "gcp") }}
    - gcp
    {{- else if eq (include "splunk-otel-collector.isNonFargateEKS" .) "true" }}
    - eks
    {{- end }}
    {{- if eq .Values.cloudProvider "azure" }}
    - azure
    {{- end }}
    {{- if and (eq .Values.distribution "openshift") (eq .Values.cloudProvider "gcp") }}
    - gcp
    {{- end }}
    {{- if eq (include "splunk-otel-collector.isNonEKSonAWS" .) "true" }}
    - ec2
    {{- end }}
    # The `system` detector goes last so it can't preclude cloud detectors from setting host/os info.
    # https://github.com/open-telemetry/opentelemetry-collector-contrib/tree/main/processor/resourcedetectionprocessor#ordering
    - system
  {{- if and (hasPrefix "gke" .Values.distribution) (not .Values.clusterName) }}
  gcp:
    resource_attributes:
      k8s.cluster.name:
        enabled: true
  {{- else if eq (include "splunk-otel-collector.isNonFargateEKS" .) "true" }}
  eks:
    node_from_env_var: K8S_NODE_NAME
    resource_attributes:
      host.id:
        enabled: true
      cloud.region:
        enabled: true
      cloud.availability_zone:
        enabled: true
      cloud.account.id:
        enabled: true
      host.name:
        enabled: true
      host.image.id:
        enabled: true
      host.type:
        enabled: true
    {{- if not .Values.clusterName }}
      k8s.cluster.name:
        enabled: true
    {{- end }}
  {{- end }}
  override: true
  timeout: 15s
{{- end }}

{{/*
Common config for adding k8s.cluster.name using the resource_detection processor
*/}}
{{- define "splunk-otel-collector.resourceDetectionProcessorKubernetesClusterName" -}}
resource_detection/k8s_cluster_name:
  detectors:
    {{- if hasPrefix "gke" .Values.distribution }}
    - gcp
    {{- else if eq (include "splunk-otel-collector.isNonFargateEKS" .) "true" }}
    - eks
    {{- else if eq .Values.distribution "openshift" }}
    - openshift
    {{- end }}
  {{- if hasPrefix "gke" .Values.distribution }}
  gcp:
    resource_attributes:
      k8s.cluster.name:
        enabled: true
      host.name:
        enabled: false
      host.id:
        enabled: false
      host.type:
        enabled: false
      cloud.provider:
        enabled: false
      cloud.platform:
        enabled: false
      cloud.account.id:
        enabled: false
      cloud.region:
        enabled: false
      cloud.availability_zone:
        enabled: false
      faas.name:
        enabled: false
      faas.version:
        enabled: false
      faas.instance:
        enabled: false
      gcp.cloud_run.job.execution:
        enabled: false
      gcp.cloud_run.job.task_index:
        enabled: false
      gcp.gce.instance.name:
        enabled: false
      gcp.gce.instance.hostname:
        enabled: false
  {{- else if eq (include "splunk-otel-collector.isNonFargateEKS" .) "true" }}
  eks:
    node_from_env_var: K8S_NODE_NAME
    resource_attributes:
      k8s.cluster.name:
        enabled: true
      cloud.provider:
        enabled: false
      cloud.platform:
        enabled: false
  {{- else if eq .Values.distribution "openshift" }}
  openshift:
    resource_attributes:
      k8s.cluster.name:
        enabled: true
      cloud.provider:
        enabled: false
      cloud.platform:
        enabled: false
      cloud.region:
        enabled: false
  {{- end }}
  override: true
  timeout: 15s
{{- end }}

{{/*
Common config for K8s attributes processor adding k8s metadata to resource attributes.
*/}}
{{- define "splunk-otel-collector.k8sAttributesProcessor" -}}
k8s_attributes:
  pod_association:
    - sources:
      - from: resource_attribute
        name: k8s.pod.uid
    - sources:
      - from: resource_attribute
        name: k8s.pod.ip
    - sources:
      - from: resource_attribute
        name: ip
    - sources:
      - from: connection
  extract:
    metadata:
      - k8s.namespace.name
      - k8s.node.name
      - k8s.pod.name
      - k8s.pod.uid
      - container.id
      - container.image.name
      - container.image.tags
    annotations:
      - key: splunk.com/sourcetype
        from: pod
      - key: {{ include "splunk-otel-collector.filterAttr" . }}
        tag_name: {{ include "splunk-otel-collector.filterAttr" . }}
        from: namespace
      - key: {{ include "splunk-otel-collector.filterAttr" . }}
        tag_name: {{ include "splunk-otel-collector.filterAttr" . }}
        from: pod
      - key: splunk.com/index
        tag_name: com.splunk.index
        from: namespace
      - key: splunk.com/index
        tag_name: com.splunk.index
        from: pod
      {{- include "splunk-otel-collector.addExtraAnnotations" . | nindent 6 }}
    {{- if .Values.extraAttributes.fromLabels }}
    labels:
      {{- include "splunk-otel-collector.addExtraLabels" . | nindent 6 }}
    {{- end }}
{{- end }}

{{/* Protect the enriching processor's runtime identity after merging Collector config overrides. */}}
{{- define "splunk-otel-collector.protectProfilingK8sAttributes" -}}
{{- $processor := deepCopy (get .processors "k8s_attributes") -}}
{{- $uidAssociation := dict "sources" (list (dict "from" "resource_attribute" "name" "k8s.pod.uid")) -}}
{{- $associations := list $uidAssociation -}}
{{- range $processor.pod_association -}}
  {{- if not (deepEqual . $uidAssociation) -}}
    {{- $associations = append $associations . -}}
  {{- end -}}
{{- end -}}
{{- $_ := set $processor "pod_association" $associations -}}

{{- range $kind := list "annotations" "labels" -}}
  {{- if and $processor.extract (hasKey $processor.extract $kind) -}}
    {{- $mappings := list -}}
    {{- range get $processor.extract $kind -}}
      {{- $tag := .tag_name | default "" -}}
      {{- if not (has $tag (list "container.id" "k8s.container.restart_count")) -}}
        {{- /* If expansion can yield a reserved name, use the Collector's namespaced default. */ -}}
        {{- $prefix := first (splitList "$" $tag) -}}
        {{- if and (contains "$" $tag) (or (hasPrefix $prefix "container.id") (hasPrefix $prefix "k8s.container.restart_count")) -}}
          {{- $mappings = append $mappings (omit . "tag_name") -}}
        {{- else -}}
          {{- $mappings = append $mappings . -}}
        {{- end -}}
      {{- end -}}
    {{- end -}}
    {{- $_ := set $processor.extract $kind $mappings -}}
  {{- end -}}
{{- end -}}
{{- $_ := set .processors "k8s_attributes" $processor -}}
{{- end }}

{{/*
Common config for K8s attributes processor adding k8s metadata to metrics resource attributes.
*/}}
{{- define "splunk-otel-collector.k8sAttributesSplunkPlatformMetrics" -}}
k8s_attributes/metrics:
  pod_association:
    - sources:
      - from: resource_attribute
        name: k8s.pod.uid
    - sources:
      - from: resource_attribute
        name: k8s.namespace.name
      - from: resource_attribute
        name: k8s.pod.name
    - sources:
      - from: resource_attribute
        name: k8s.pod.ip
    - sources:
      - from: connection
  extract:
    metadata: []
    annotations:
      - key: splunk.com/sourcetype
        tag_name: com.splunk.sourcetype
        from: namespace
      - key: splunk.com/sourcetype
        tag_name: com.splunk.sourcetype
        from: pod
      - key: splunk.com/metricsSourcetype
        tag_name: com.splunk.sourcetype
        from: namespace
      - key: splunk.com/metricsSourcetype
        tag_name: com.splunk.sourcetype
        from: pod
      - key: splunk.com/metricsIndex
        tag_name: com.splunk.index
        from: namespace
      - key: splunk.com/metricsIndex
        tag_name: com.splunk.index
        from: pod
{{- end }}

{{- define "splunk-otel-collector.hasCustomOtlpMetricsPipeline" -}}
{{- $config := ternary .Values.gateway.config .Values.agent.config .Values.gateway.enabled | default dict -}}
{{- $service := $config.service | default dict -}}
{{- $pipelines := $service.pipelines | default dict -}}
{{- $found := false -}}
{{- range $name, $pipeline := $pipelines -}}
  {{- if and (hasPrefix "metrics/" $name) (kindIs "map" $pipeline) -}}
    {{- $receivers := get $pipeline "receivers" -}}
    {{- if and (kindIs "slice" $receivers) (has "otlp" $receivers) -}}
      {{- $found = true -}}
    {{- end -}}
  {{- end -}}
{{- end -}}
{{- $found -}}
{{- end }}

{{- define "splunk-otel-collector.profilingMetricsEnabled" -}}
{{- $config := ternary .Values.gateway.config .Values.agent.config .Values.gateway.enabled | default dict -}}
{{- $service := $config.service | default dict -}}
{{- $pipelines := $service.pipelines | default dict -}}
{{- $metrics := $pipelines.metrics | default dict -}}
{{- $requested := and .Values.splunkObservability.profilingMetricsContainerIdEnabled (eq (include "splunk-otel-collector.profilingEnabled" .) "true") (eq (include "splunk-otel-collector.o11yMetricsEnabled" .) "true") -}}
{{- if and $requested (eq (include "splunk-otel-collector.hasCustomOtlpMetricsPipeline" .) "true") -}}
  {{- fail "splunkObservability.profilingMetricsContainerIdEnabled cannot be used with a custom metrics/<name> pipeline that also receives otlp: the OTLP receiver would fan out the same metrics to both pipelines. Use a distinct receiver for the custom pipeline or disable this option." -}}
{{- end -}}
{{- /* An explicit receiver list replaces the chart's metrics intake and connector references. */ -}}
{{- and $requested (not (hasKey $metrics "receivers")) -}}
{{- end }}

{{- define "splunk-otel-collector.profilingLogsPreserveContainerID" -}}
{{- $config := ternary .Values.gateway.config .Values.agent.config .Values.gateway.enabled | default dict -}}
{{- $service := $config.service | default dict -}}
{{- $pipelines := $service.pipelines | default dict -}}
{{- $logs := get $pipelines "logs" -}}
{{- $fields := .Values.splunkPlatform.fieldNameConvention -}}
{{- /* This wiring relies on the default logs processors and exporters. */ -}}
{{- and (eq (include "splunk-otel-collector.profilingMetricsEnabled" .) "true") $fields.renameFieldsSck (not $fields.keepOtelConvention)
    (or (not (hasKey $pipelines "logs")) (kindIs "map" $logs))
    (not (hasKey ($logs | default dict) "processors")) (not (hasKey ($logs | default dict) "exporters")) -}}
{{- end }}

{{- define "splunk-otel-collector.platformSckLogsEnabled" -}}
{{- and (eq (include "splunk-otel-collector.profilingLogsPreserveContainerID" .) "true") (eq (include "splunk-otel-collector.logsEnabled" .) "true") -}}
{{- end }}

{{- define "splunk-otel-collector.platformSckLogsProcessor" -}}
resource/platform_sck:
  attributes:
    - key: container.id
      action: delete
{{- end }}

{{- define "splunk-otel-collector.platformSckLogsPipeline" -}}
logs/platform_sck:
  receivers: [forward/platform_sck_logs]
  processors: [resource/platform_sck]
  exporters:
    {{- if eq (include "splunk-otel-collector.platformLogsViaOtlpEnabled" .) "true" }}
    - {{ include "splunk-otel-collector.otlpPlatformLogsExporterName" . }}
    {{- else }}
    - splunk_hec/platform_logs
    {{- end }}
{{- end }}

{{- define "splunk-otel-collector.hasCustomContainerID" -}}
{{- $found := false -}}
{{- range .Values.extraAttributes.custom -}}
  {{- if eq .name "container.id" -}}
    {{- $found = true -}}
  {{- end -}}
{{- end -}}
{{- $found -}}
{{- end }}

{{- define "splunk-otel-collector.profilingMetricsProcessor" -}}
transform/profiling_metrics:
  error_mode: ignore
  metric_statements:
    - context: resource
      statements:
        - 'delete_key(resource.attributes, "container.id") where not IsString(resource.attributes["container.id"]) or resource.attributes["container.id"] == ""'
    - context: datapoint
      statements:
        # SignalFx combines resource and data-point attributes into the same dimension list.
        - 'delete_key(datapoint.attributes, "container.id") where resource.attributes["container.id"] != nil or not IsString(datapoint.attributes["container.id"]) or datapoint.attributes["container.id"] == ""'
transform/profiling_save_resource:
  error_mode: propagate
  metric_statements:
    - context: resource
      statements:
        # Copy first so a sender attribute with the same key survives restoration.
        - 'merge_maps(cache, resource.attributes, "upsert")'
        - 'set(resource.attributes["splunk.profiling.original_resource_attributes"], cache)'
transform/profiling_restore_resource:
  error_mode: propagate
  metric_statements:
    - context: resource
      statements:
        # Keep the runtime ID from the shared processor and the sender's original dimensions.
        - 'set(resource.attributes["splunk.profiling.original_resource_attributes"]["container.id"], resource.attributes["container.id"]) where IsString(resource.attributes["container.id"]) and resource.attributes["container.id"] != ""'
        - 'merge_maps(cache, resource.attributes["splunk.profiling.original_resource_attributes"], "upsert")'
        - 'set(resource.attributes, cache)'
{{- end }}

{{- define "splunk-otel-collector.profilingMetricsConnectors" -}}
forward/profiling_metrics: {}
routing/profiling_metrics:
  default_pipelines: [metrics]
  table:
    # Route individual points so a sender-supplied data-point ID survives even
    # when other points on the same resource need a Kubernetes lookup.
    - context: datapoint
      condition: >-
        resource.attributes["container.id"] == nil and datapoint.attributes["container.id"] == nil
        and IsString(resource.attributes["k8s.pod.uid"]) and resource.attributes["k8s.pod.uid"] != ""
        and IsString(resource.attributes["k8s.container.name"]) and resource.attributes["k8s.container.name"] != ""
      pipelines: [metrics/profiling_lookup]
{{- end }}

{{- define "splunk-otel-collector.profilingMetricsPipelines" -}}
metrics/profiling_ingest:
  receivers: [otlp]
  processors: [transform/profiling_metrics]
  exporters: [routing/profiling_metrics]
metrics/profiling_lookup:
  receivers: [routing/profiling_metrics]
  processors: [transform/profiling_save_resource, k8s_attributes, transform/profiling_restore_resource]
  exporters: [forward/profiling_metrics]
{{- end }}

{{/*
Resource processor for logs manipulations
*/}}
{{- define "splunk-otel-collector.resourceLogsProcessor" -}}
resource/logs:
  attributes:
    {{- if .Values.splunkPlatform.sourcetype }}
    - key: com.splunk.sourcetype
      value: "{{.Values.splunkPlatform.sourcetype }}"
      action: upsert
    {{- end }}
    - key: com.splunk.sourcetype
      from_attribute: k8s.pod.annotation.splunk.com/sourcetype
      action: upsert
    - key: k8s.pod.annotation.splunk.com/sourcetype
      action: delete
    - key: {{ include "splunk-otel-collector.filterAttr" . }}
      action: delete
    {{- if .Values.splunkPlatform.fieldNameConvention.renameFieldsSck }}
    - key: container_name
      from_attribute: k8s.container.name
      action: upsert
    - key: container_id
      from_attribute: container.id
      action: upsert
    - key: pod
      from_attribute: k8s.pod.name
      action: upsert
    - key: pod_uid
      from_attribute: k8s.pod.uid
      action: upsert
    - key: namespace
      from_attribute: k8s.namespace.name
      action: upsert
    - key: label_app
      from_attribute: k8s.pod.label.app
      action: upsert
    {{- if not .Values.splunkPlatform.fieldNameConvention.keepOtelConvention }}
    - key: k8s.container.name
      action: delete
    {{- if ne (include "splunk-otel-collector.profilingLogsPreserveContainerID" .) "true" }}
    - key: container.id
      action: delete
    {{- end }}
    - key: k8s.pod.name
      action: delete
    - key: k8s.pod.uid
      action: delete
    - key: k8s.namespace.name
      action: delete
    - key: k8s.pod.label.app
      action: delete
    {{- end }}
    {{- end }}
{{- end }}

{{/*
Resource processor for Splunk Platform log defaults when logs are sent via OTLP.
*/}}
{{- define "splunk-otel-collector.otlpPlatformLogsResourceProcessor" -}}
resource/otlp_platform_logs:
  attributes:
    - key: com.splunk.index
      value: {{ .Values.splunkPlatform.index | quote }}
      action: insert
{{- end }}

{{/*
Resource processor for metrics manipulations
*/}}
{{- define "splunk-otel-collector.resourceMetricsProcessor" -}}
resource/metrics:
  attributes:
    # Insert the sourcetype value from values.yaml if it has not already been set through annotations.
    - key: com.splunk.sourcetype
      {{- if .Values.splunkPlatform.metricsSourcetype }}
      value: {{.Values.splunkPlatform.metricsSourcetype | quote }}
      {{- else }}
      value: {{.Values.splunkPlatform.sourcetype | quote }}
      {{- end }}
      action: insert
{{- end }}

{{/*
The transform processor adds service.name attribute to logs the same way as it's done by istio for the generated traces
https://github.com/istio/istio/blob/6237cb4e63cf9a332327cc0a815d6b46257e6f8a/pkg/config/analysis/analyzers/testdata/common/sidecar-injector-configmap.yaml#L110-L115
This enables the correlation between logs and traces in Splunk Observability Cloud.
*/}}
{{- define "splunk-otel-collector.transformLogsProcessor" -}}
transform/istio_service_name:
  error_mode: ignore
  log_statements:
    - context: resource
      statements:
        - set(attributes["service.name"], Concat([attributes["k8s.pod.label.app"], attributes["k8s.namespace.name"]], ".")) where attributes["service.name"] == nil and attributes["k8s.pod.label.app"] != nil and attributes["k8s.namespace.name"] != nil
        - set(cache["owner_name"], attributes["k8s.pod.name"]) where attributes["service.name"] == nil and attributes["k8s.pod.name"] != nil
        # Name of the object owning the pod is taken from "k8s.pod.name" attribute by stripping the pod suffix according
        # to the k8s name generation rules (we don't want to put pressure on the k8s API server to get the owner name):
        # https://github.com/kubernetes/apimachinery/blob/ff522ab81c745a9ac5f7eeb7852fac134194a3b6/pkg/util/rand/rand.go#L92-L127
        - replace_pattern(cache["owner_name"], "^(.+?)-(?:(?:[0-9bcdf]+-)?[bcdfghjklmnpqrstvwxz2456789]{5}|[0-9]+)$$", "$$1") where attributes["service.name"] == nil and cache["owner_name"] != nil
        - set(attributes["service.name"], Concat([cache["owner_name"], attributes["k8s.namespace.name"]], ".")) where attributes["service.name"] == nil and cache["owner_name"] != nil and attributes["k8s.namespace.name"] != nil
{{- end }}

{{/*
Filter logs processor
*/}}
{{- define "splunk-otel-collector.filterLogsProcessors" -}}
# Drop logs coming from pods and namespaces with splunk.com/exclude annotation.
filter/logs:
  error_mode: ignore
  log_conditions:
  {{- if .Values.logsCollection.containers.useSplunkIncludeAnnotation }}
    - 'resource.attributes["splunk.com/include"] != "true"'
  {{- else }}
    - 'resource.attributes["splunk.com/exclude"] == "true"'
  {{- end }}
{{- end }}

{{/*
Splunk Platform Logs exporter via OTLP (Splunk Connect for OTLP)
*/}}
{{- define "splunk-otel-collector.otlpPlatformLogsExporter" -}}
{{- if eq .Values.splunkPlatform.otlpIngest.protocol "http" }}
otlp_http/platform_logs:
  endpoint: {{ .Values.splunkPlatform.otlpIngest.endpoint | quote }}
  tls:
    insecure: {{ .Values.splunkPlatform.otlpIngest.insecure }}
    insecure_skip_verify: {{ .Values.splunkPlatform.otlpIngest.insecureSkipVerify }}
    {{- if .Values.splunkPlatform.otlpIngest.clientCert }}
    cert_file: /otel/etc/splunk_platform_otlp_client_cert
    {{- end }}
    {{- if .Values.splunkPlatform.otlpIngest.clientKey }}
    key_file: /otel/etc/splunk_platform_otlp_client_key
    {{- end }}
    {{- if .Values.splunkPlatform.otlpIngest.caFile }}
    ca_file: /otel/etc/splunk_platform_otlp_ca_file
    {{- end }}
{{- else }}
otlp/platform_logs:
  endpoint: {{ .Values.splunkPlatform.otlpIngest.endpoint | quote }}
  tls:
    insecure: {{ .Values.splunkPlatform.otlpIngest.insecure }}
    insecure_skip_verify: {{ .Values.splunkPlatform.otlpIngest.insecureSkipVerify }}
    {{- if .Values.splunkPlatform.otlpIngest.clientCert }}
    cert_file: /otel/etc/splunk_platform_otlp_client_cert
    {{- end }}
    {{- if .Values.splunkPlatform.otlpIngest.clientKey }}
    key_file: /otel/etc/splunk_platform_otlp_client_key
    {{- end }}
    {{- if .Values.splunkPlatform.otlpIngest.caFile }}
    ca_file: /otel/etc/splunk_platform_otlp_ca_file
    {{- end }}
{{- end }}
  retry_on_failure:
    enabled: {{ .Values.splunkPlatform.retryOnFailure.enabled }}
    initial_interval: {{ .Values.splunkPlatform.retryOnFailure.initialInterval }}
    max_interval: {{ .Values.splunkPlatform.retryOnFailure.maxInterval }}
    {{- if .Values.featureGates.noDropLogsPipeline }}
    max_elapsed_time: 0s
    {{- else }}
    max_elapsed_time: {{ .Values.splunkPlatform.retryOnFailure.maxElapsedTime }}
    {{- end }}
  sending_queue:
    enabled:  {{ .Values.splunkPlatform.sendingQueue.enabled }}
    {{- if .addPersistentStorage }}
    storage: file_storage/persistent_queue
    {{- end }}
    num_consumers: {{ .Values.splunkPlatform.sendingQueue.numConsumers }}
    {{- if .Values.featureGates.noDropLogsPipeline }}
    block_on_overflow: true
    sizer: items
    batch:
      flush_timeout: 200ms
      min_size: 2048
    queue_size: {{ max 10000 .Values.splunkPlatform.sendingQueue.queueSize }}
    {{- else }}
    queue_size: {{ .Values.splunkPlatform.sendingQueue.queueSize }}
    {{- end }}
{{- end -}}

{{/*
Splunk Platform Logs exporter
*/}}
{{- define "splunk-otel-collector.splunkPlatformLogsExporter" -}}
splunk_hec/platform_logs:
  endpoint: {{ .Values.splunkPlatform.endpoint | quote }}
  token: "{{ include "splunk-otel-collector.splunkPlatformHecToken" . }}"
  index: {{ .Values.splunkPlatform.index | quote }}
  source: {{ .Values.splunkPlatform.source | quote }}
  keepalive:
    idle_conn_timeout: {{ .Values.splunkPlatform.idleConnTimeout }}
    max_idle_conns: {{ .Values.splunkPlatform.maxConnections }}
    max_idle_conns_per_host: {{ .Values.splunkPlatform.maxConnections }}
  disable_compression: {{ .Values.splunkPlatform.disableCompression }}
  timeout: {{ .Values.splunkPlatform.timeout }}
  splunk_app_name: {{ .Chart.Name }}-chart
  splunk_app_version: {{ .Chart.Version }}
  profiling_data_enabled: false
  tls:
    insecure_skip_verify: {{ .Values.splunkPlatform.insecureSkipVerify }}
    {{- if .Values.splunkPlatform.clientCert }}
    cert_file: /otel/etc/splunk_platform_hec_client_cert
    {{- end }}
    {{- if .Values.splunkPlatform.clientKey  }}
    key_file: /otel/etc/splunk_platform_hec_client_key
    {{- end }}
    {{- if .Values.splunkPlatform.caFile }}
    ca_file: /otel/etc/splunk_platform_hec_ca_file
    {{- end }}
  retry_on_failure:
    enabled: {{ .Values.splunkPlatform.retryOnFailure.enabled }}
    initial_interval: {{ .Values.splunkPlatform.retryOnFailure.initialInterval }}
    max_interval: {{ .Values.splunkPlatform.retryOnFailure.maxInterval }}
    {{- if .Values.featureGates.noDropLogsPipeline }}
    max_elapsed_time: 0s
    {{- else }}
    max_elapsed_time: {{ .Values.splunkPlatform.retryOnFailure.maxElapsedTime }}
    {{- end }}
  sending_queue:
    enabled:  {{ .Values.splunkPlatform.sendingQueue.enabled }}
    {{- if .addPersistentStorage }}
    storage: file_storage/persistent_queue
    {{- end }}
    num_consumers: {{ .Values.splunkPlatform.sendingQueue.numConsumers }}
    {{- if .Values.featureGates.noDropLogsPipeline }}
    sizer: items
    block_on_overflow: true
    batch:
      flush_timeout: 200ms
      min_size: 2048
    queue_size: {{ max 10000 .Values.splunkPlatform.sendingQueue.queueSize }}
    {{- else }}
    queue_size: {{ .Values.splunkPlatform.sendingQueue.queueSize }}
    {{- end }}
{{- end }}

{{/*
Splunk Platform Metrics exporter
*/}}
{{- define "splunk-otel-collector.splunkPlatformMetricsExporter" -}}
splunk_hec/platform_metrics:
  endpoint: {{ .Values.splunkPlatform.endpoint | quote }}
  token: "{{ include "splunk-otel-collector.splunkPlatformHecToken" . }}"
  index: {{ .Values.splunkPlatform.metricsIndex | quote }}
  source: {{ .Values.splunkPlatform.source | quote }}
  keepalive:
    idle_conn_timeout: {{ .Values.splunkPlatform.idleConnTimeout }}
    max_idle_conns: {{ .Values.splunkPlatform.maxConnections }}
    max_idle_conns_per_host: {{ .Values.splunkPlatform.maxConnections }}
  disable_compression: {{ .Values.splunkPlatform.disableCompression }}
  timeout: {{ .Values.splunkPlatform.timeout }}
  splunk_app_name: {{ .Chart.Name }}-chart
  splunk_app_version: {{ .Chart.Version }}
  tls:
    insecure_skip_verify: {{ .Values.splunkPlatform.insecureSkipVerify }}
    {{- if .Values.splunkPlatform.clientCert }}
    cert_file: /otel/etc/splunk_platform_hec_client_cert
    {{- end }}
    {{- if .Values.splunkPlatform.clientKey  }}
    key_file: /otel/etc/splunk_platform_hec_client_key
    {{- end }}
    {{- if .Values.splunkPlatform.caFile }}
    ca_file: /otel/etc/splunk_platform_hec_ca_file
    {{- end }}
  retry_on_failure:
    enabled: {{ .Values.splunkPlatform.retryOnFailure.enabled }}
    initial_interval: {{ .Values.splunkPlatform.retryOnFailure.initialInterval }}
    max_interval: {{ .Values.splunkPlatform.retryOnFailure.maxInterval }}
    max_elapsed_time: {{ .Values.splunkPlatform.retryOnFailure.maxElapsedTime }}
  sending_queue:
    enabled:  {{ .Values.splunkPlatform.sendingQueue.enabled }}
    num_consumers: {{ .Values.splunkPlatform.sendingQueue.numConsumers }}
    queue_size: {{ .Values.splunkPlatform.sendingQueue.queueSize }}
    {{- if .addPersistentStorage }}
    storage: file_storage/persistent_queue
    {{- end }}
{{- end }}

{{/*
Splunk Platform Traces exporter
*/}}
{{- define "splunk-otel-collector.splunkPlatformTracesExporter" -}}
splunk_hec/platform_traces:
  endpoint: {{ .Values.splunkPlatform.endpoint | quote }}
  token: "{{ include "splunk-otel-collector.splunkPlatformHecToken" . }}"
  index: {{ .Values.splunkPlatform.tracesIndex | quote }}
  source: {{ .Values.splunkPlatform.source | quote }}
  {{- if .Values.splunkPlatform.sourcetype }}
  sourcetype: {{ .Values.splunkPlatform.sourcetype | quote }}
  {{- end }}
  keepalive:
    idle_conn_timeout: {{ .Values.splunkPlatform.idleConnTimeout }}
    max_idle_conns: {{ .Values.splunkPlatform.maxConnections }}
    max_idle_conns_per_host: {{ .Values.splunkPlatform.maxConnections }}
  disable_compression: {{ .Values.splunkPlatform.disableCompression }}
  timeout: {{ .Values.splunkPlatform.timeout }}
  splunk_app_name: {{ .Chart.Name }}-chart
  splunk_app_version: {{ .Chart.Version }}
  tls:
    insecure_skip_verify: {{ .Values.splunkPlatform.insecureSkipVerify }}
    {{- if .Values.splunkPlatform.clientCert }}
    cert_file: /otel/etc/splunk_platform_hec_client_cert
    {{- end }}
    {{- if .Values.splunkPlatform.clientKey  }}
    key_file: /otel/etc/splunk_platform_hec_client_key
    {{- end }}
    {{- if .Values.splunkPlatform.caFile }}
    ca_file: /otel/etc/splunk_platform_hec_ca_file
    {{- end }}
  retry_on_failure:
    enabled: {{ .Values.splunkPlatform.retryOnFailure.enabled }}
    initial_interval: {{ .Values.splunkPlatform.retryOnFailure.initialInterval }}
    max_interval: {{ .Values.splunkPlatform.retryOnFailure.maxInterval }}
    max_elapsed_time: {{ .Values.splunkPlatform.retryOnFailure.maxElapsedTime }}
  sending_queue:
    enabled:  {{ .Values.splunkPlatform.sendingQueue.enabled }}
    num_consumers: {{ .Values.splunkPlatform.sendingQueue.numConsumers }}
    queue_size: {{ .Values.splunkPlatform.sendingQueue.queueSize }}
    {{- if .addPersistentStorage }}
    storage: file_storage/persistent_queue
    {{- end }}
{{- end }}

{{/*
Add Extra Labels
*/}}
{{- define "splunk-otel-collector.addExtraLabels" -}}
{{- with .Values.extraAttributes.fromLabels }}
{{ . | toYaml}}
{{- end }}
{{- end }}

{{/*
Add Extra Annotations
*/}}
{{- define "splunk-otel-collector.addExtraAnnotations" -}}
{{- with .Values.extraAttributes.fromAnnotations }}
{{ . | toYaml}}
{{- end }}
{{- end }}

{{/*
Generates prometheus receiver config for internal metrics.
Provide the component name as the input.
*/}}
{{- define "splunk-otel-collector.prometheusInternalMetrics" -}}
{{- $receiver := .receiver | lower | replace "-" "_" }}
{{- $job := .receiver | lower }}
{{- $port := .port | default "8889" }}
{{- $collectionInterval := required "defaultCollectionInterval is required" .collectionInterval }}
prometheus/{{ $receiver }}:
  config:
    scrape_configs:
    - job_name: "otel-{{ $job }}"
      metric_relabel_configs:
      - action: drop
        regex: "promhttp_metric_handler_errors.*"
        source_labels:
        - __name__
      - action: drop
        regex: "otelcol_processor_batch_.*"
        source_labels:
        - __name__
      - action: drop
        regex: ".*otelcol\\.k8s\\.pod\\.association"
        source_labels:
        - __name__
      scrape_interval: {{ $collectionInterval }}
      static_configs:
      - targets: [localhost:{{ $port }}]
{{- end }}

{{/*
Common config for OpAMP extension
*/}}
{{- define "splunk-otel-collector.opampExtension" -}}
{{- if eq (include "splunk-otel-collector.directO11yOpampEnabled" .) "true" }}
{{- $forceDirectEndpoint := .forceDirectEndpoint | default false }}
opamp/splunk_o11y:
  server:
    http:
      {{- if and .Values.gateway.enabled (not $forceDirectEndpoint) }}
      endpoint: http://{{ include "splunk-otel-collector.fullname" . }}:4320/v1/opamp
      {{- else }}
      endpoint: {{ include "splunk-otel-collector.o11yIngestUrl" . }}/v1/opamp
      {{- end }}
      polling_interval: 30s
      headers:
        X-SF-Token: "{{ include "splunk-otel-collector.splunkObservabilityAccessToken" . }}"
  agent_description:
    include_resource_attributes: true
{{- end }}
{{- end }}

{{/*
Common config for Splunk O11Y OpAmp Ingest HTTP Forwarder extension
*/}}
{{- define "splunk-otel-collector.o11yOpAmpHttpForwarderExtension" -}}
{{- if eq (include "splunk-otel-collector.directO11yOpampEnabled" .) "true" }}
{{- $forceDirectEndpoint := .forceDirectEndpoint | default false }}
http_forwarder/opamp_splunk_o11y:
  ingress:
      endpoint: "0.0.0.0:4320"
  egress:
      {{- if and .Values.gateway.enabled (not $forceDirectEndpoint) }}
      endpoint: http://{{ include "splunk-otel-collector.fullname" . }}:4320
      {{- else }}
      endpoint: {{ include "splunk-otel-collector.o11yIngestUrl" . }}
      {{- end }}
      {{- if not .tokenPassthrough }}
      headers:
        X-SF-Token: "{{ include "splunk-otel-collector.splunkObservabilityAccessToken" . }}"
      {{- end }}
{{- end }}
{{- end }}

{{/* Input durations have already passed the values schema. */}}
{{- define "splunk-otel-collector.intervalSeconds" -}}
{{- $milliseconds := int64 0 -}}
{{/* Maximum Go duration, expressed in milliseconds. */}}
{{- $maxMilliseconds := int64 9223372036854 -}}
{{- $multipliers := dict "h" 3600000 "m" 60000 "s" 1000 "ms" 1 -}}
{{- range regexFindAll "[0-9]+(ms|s|m|h)" . -1 -}}
  {{/* Strip leading zeros to avoid Sprig's octal parsing. */}}
  {{- $digits := regexReplaceAll "^0+" (regexFind "[0-9]+" .) "" | default "0" -}}
  {{- $number := int64 $digits -}}
  {{- $multiplier := get $multipliers (regexFind "(ms|s|m|h)$" .) -}}
  {{- if or (gt (len $digits) 13) (gt $number (div (sub $maxMilliseconds $milliseconds) $multiplier)) -}}
    {{- fail "Legacy control-plane interval exceeds the maximum supported Go duration" -}}
  {{- end -}}
  {{- $milliseconds = add $milliseconds (mul $number $multiplier) -}}
{{- end -}}
{{- if or (lt $milliseconds 1000) (ne (mod $milliseconds 1000) 0) -}}
  {{- fail "Legacy control-plane monitors require whole seconds (at least 1s)" -}}
{{- end -}}
{{- div $milliseconds 1000 -}}
{{- end -}}
