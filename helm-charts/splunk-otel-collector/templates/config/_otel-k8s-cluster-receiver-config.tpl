{{/*
Config for the otel-collector k8s cluster receiver deployment.
The values can be overridden in .Values.clusterReceiver.config
*/}}
{{- define "splunk-otel-collector.clusterReceiverConfig" -}}
{{- if and .Values.clusterReceiver.sendThroughGateway (not .Values.gateway.enabled) }}
{{- fail "clusterReceiver.sendThroughGateway requires gateway.enabled" }}
{{- end }}
{{- $useEntityEventsForK8sProperties := eq (include "splunk-otel-collector.k8sEntityEventsForPropertiesEnabled" .) "true" -}}
{{- $throughGateway := eq (include "splunk-otel-collector.clusterReceiverThroughGateway" .) "true" -}}
{{- $forwardK8sMetadata := and $throughGateway (eq (include "splunk-otel-collector.o11yMetricsEnabled" .) "true") (not $useEntityEventsForK8sProperties) -}}
{{- $k8sEntityEvents := and (eq (include "splunk-otel-collector.splunkO11yEnabled" .) "true") (or .Values.featureGates.enableK8sEntities $useEntityEventsForK8sProperties) -}}
extensions:
  {{- include "splunk-otel-collector.opampExtension" . | nindent 2 }}
  health_check:
    endpoint: 0.0.0.0:13134

  {{- if eq .Values.distribution "eks/fargate" }}
  # k8s_observer w/ pod and node detection for eks/fargate deployment
  k8s_observer:
    auth_type: serviceAccount
    observe_pods: true
    observe_nodes: true
  {{- end }}

receivers:
  # Prometheus receiver scraping metrics from the pod itself
  {{- include "splunk-otel-collector.prometheusInternalMetrics" (dict "receiver" "k8s-cluster-receiver" "port" "8899" "collectionInterval" .Values.defaultCollectionInterval) | nindent 2}}

  k8s_cluster:
    collection_interval: {{ .Values.defaultCollectionInterval }}
    auth_type: serviceAccount
    {{- if eq (include "splunk-otel-collector.o11yMetricsEnabled" $) "true" }}
    {{- if $useEntityEventsForK8sProperties }}
    # Entity events resend the full state of all objects on every periodic collection.
    metadata_collection_interval: 6h
    {{- else }}
    metadata_exporters: [signalfx]
    {{- end }}
    resource_attributes:
      k8s.hpa.scaletargetref.kind:
        enabled: true
      k8s.hpa.scaletargetref.name:
        enabled: true
      k8s.kubelet.version:
        enabled: true
      k8s.pod.qos_class:
        enabled: true
      k8s.service.publish_not_ready_addresses:
        enabled: true
      k8s.service.traffic_distribution:
        enabled: true
    metrics:
      k8s.container.status.reason:
        enabled: true
      k8s.node.condition:
        enabled: true
      k8s.pod.status_reason:
        enabled: true
      k8s.service.endpoint.count:
        enabled: true
      k8s.service.load_balancer.ingress.count:
        enabled: true
      k8s.persistentvolume.status.phase:
        enabled: true
      k8s.persistentvolume.storage.capacity:
        enabled: true
      k8s.persistentvolumeclaim.status.phase:
        enabled: true
      k8s.persistentvolumeclaim.storage.capacity:
        enabled: true
      k8s.persistentvolumeclaim.storage.request:
        enabled: true
    {{- end }}
    {{- if eq .Values.distribution "openshift" }}
    distribution: openshift
    {{- end }}
  {{- if (eq (include "splunk-otel-collector.clusterReceiverObjectsPipelineEnabled" .) "true") }}
  k8s_objects:
    auth_type: serviceAccount
    objects: {{ .Values.clusterReceiver.k8sObjects | toYaml | nindent 6 }}
  {{- end }}
  {{- if eq (include "splunk-otel-collector.clusterReceiverEventsPipelineEnabled" $) "true" }}
  k8s_events:
    auth_type: serviceAccount
  {{- end }}
  {{- if eq (include "splunk-otel-collector.o11yInfraMonEventsEnabled" .) "true" }}
  smartagent/kubernetes-events:
    type: kubernetes-events
    alwaysClusterReporter: true
    whitelistedEvents:
    - reason: Created
      involvedObjectKind: Pod
    - reason: Unhealthy
      involvedObjectKind: Pod
    - reason: Failed
      involvedObjectKind: Pod
    - reason: FailedCreate
      involvedObjectKind: Job
  {{- end }}
  {{- if eq .Values.distribution "eks/fargate" }}
  # dynamically created kubelet_stats receiver to report all Fargate "node" kubelet stats
  # with exception of collector "node's" own since Fargate forbids connection.
  receiver_creator:
    receivers:
      kubelet_stats:
        rule: type == "k8s.node" && name contains "fargate"
        config:
          auth_type: serviceAccount
          collection_interval: {{ .Values.defaultCollectionInterval }}
          endpoint: "`joinHostPort(endpoint, kubelet_endpoint_port)`"
          extra_metadata_labels:
            - container.id
          metric_groups:
            - container
            - pod
            - node
    watch_observers:
      - k8s_observer
  {{- end }}

  {{- if and (hasPrefix "eks" .Values.distribution) .Values.featureGates.enableEKSApiServerMetrics }}
  prometheus/kubernetes-apiserver:
    config:
      scrape_configs:
        - job_name: 'kubernetes-apiserver'
          scrape_interval: {{ .Values.agent.controlPlaneMetrics.scrapeInterval | default .Values.defaultCollectionInterval }}
          tls_config:
            ca_file: /var/run/secrets/kubernetes.io/serviceaccount/ca.crt
          authorization:
            credentials_file: /var/run/secrets/kubernetes.io/serviceaccount/token
          scheme: https
          static_configs:
            - targets:
              - ${KUBERNETES_SERVICE_HOST}:443
          metric_relabel_configs:
            - source_labels: [__name__]
              action: keep
              regex: "(apiserver_longrunning_requests|\
                apiserver_request_duration_seconds|\
                apiserver_storage_objects|\
                apiserver_resource_objects|\
                apiserver_response_sizes|\
                apiserver_request_total|\
                kubernetes_build_info|\
                rest_client_requests_total|\
                rest_client_request_duration_seconds|\
                apiserver_storage_size_bytes|\
                apiserver_requested_deprecated_apis)(?:_sum|_count|_bucket)?"
  {{- end }}

processors:
  {{- include "splunk-otel-collector.otelMemoryLimiterConfig" . | nindent 2 }}

  {{- if (eq (include "splunk-otel-collector.platformMetricsEnabled" $) "true") }}
  {{- include "splunk-otel-collector.k8sAttributesSplunkPlatformMetrics" . | nindent 2 }}
    filter:
      node_from_env_var: K8S_NODE_NAME
  {{- if or .Values.splunkPlatform.metricsSourcetype .Values.splunkPlatform.sourcetype }}
  {{- include "splunk-otel-collector.resourceMetricsProcessor" . | nindent 2 }}
  {{- end }}
  {{- end }}

  batch:
    send_batch_max_size: 32768

  {{- include "splunk-otel-collector.resourceDetectionProcessor" . | nindent 2 }}
  {{- if eq (include "splunk-otel-collector.autoDetectClusterName" .) "true" }}
  {{- include "splunk-otel-collector.resourceDetectionProcessorKubernetesClusterName" . | nindent 2 }}
  {{- end }}

  transform/k8shpascaletargetref:
    error_mode: ignore
    metric_statements:
    - context: resource
      statements:
      - set(resource.attributes["k8s.replicaset.name"], resource.attributes["k8s.hpa.scaletargetref.name"])
        where IsMatch(resource.attributes["k8s.hpa.scaletargetref.kind"], "ReplicaSet")
      - set(resource.attributes["k8s.statefulset.name"], resource.attributes["k8s.hpa.scaletargetref.name"])
        where IsMatch(resource.attributes["k8s.hpa.scaletargetref.kind"], "StatefulSet")
      - set(resource.attributes["k8s.deployment.name"], resource.attributes["k8s.hpa.scaletargetref.name"])
        where IsMatch(resource.attributes["k8s.hpa.scaletargetref.kind"], "Deployment")

  {{- if and (and (hasPrefix "eks" .Values.distribution) .Values.featureGates.enableEKSApiServerMetrics) (eq (include "splunk-otel-collector.o11yMetricsEnabled" .) "true") }}
  transform/limit_histogram_buckets:
    error_mode: ignore
    metric_statements:
      - context: datapoint
        statements:
          - merge_histogram_buckets(32, method="limit_buckets")
  {{- end }}

  {{- if eq (include "splunk-otel-collector.o11yInfraMonEventsEnabled" .) "true" }}
  resource/add_event_k8s:
    attributes:
      - action: insert
        key: kubernetes_cluster
        value: {{ .Values.clusterName }}
  {{- end }}

  {{- if (eq (include "splunk-otel-collector.platformLogsViaOtlpEnabled" .) "true") }}
  {{- include "splunk-otel-collector.otlpPlatformLogsResourceProcessor" . | nindent 2 }}
  {{- end }}

  {{- if eq (include "splunk-otel-collector.clusterReceiverEventsPipelineEnabled" $) "true" }}

  # Add k8s event attributes - k8s.<kind>.name and k8s.<kind>.uid
  transform/k8sevents:
    error_mode: ignore
    log_statements:
      - conditions:
          - resource.attributes["k8s.object.kind"] == "HorizontalPodAutoscaler"
        statements:
          - set(resource.attributes["k8s.hpa.name"], resource.attributes["k8s.object.name"])
          - set(resource.attributes["k8s.hpa.uid"], resource.attributes["k8s.object.uid"])
      - conditions:
          - resource.attributes["k8s.object.kind"] != "HorizontalPodAutoscaler"
        statements:
          - set(resource.attributes[Concat(["k8s", ConvertCase(resource.attributes["k8s.object.kind"], "lower"), "name"], ".")], resource.attributes["k8s.object.name"])
          - set(resource.attributes[Concat(["k8s", ConvertCase(resource.attributes["k8s.object.kind"], "lower"), "uid"], ".")], resource.attributes["k8s.object.uid"])
      - conditions:
          - resource.attributes["k8s.object.kind"] == "Pod" and IsMatch(resource.attributes["k8s.object.fieldpath"], "spec\\.containers.*")
        statements:
          - merge_maps(resource.cache, ExtractPatterns(resource.attributes["k8s.object.fieldpath"], "spec.containers\\{(?P<k8s_container_name>[^\\}]+)\\}"), "insert")
          - set(resource.attributes["k8s.container.name"], resource.cache["k8s_container_name"])

  {{- if (eq (include "splunk-otel-collector.platformLogsViaOtlpEnabled" .) "true") }}
  transform/add_events_sourcetype:
    log_statements:
      - context: log
        statements:
          - set(resource.attributes["com.splunk.sourcetype"], "kube:events")
  {{- end }}

  # Drop high cardinality k8s event attributes
  attributes/drop_event_attrs:
    actions:
      - key: k8s.event.start_time
        action: delete
      - key: k8s.event.name
        action: delete
      - key: k8s.event.uid
        action: delete
  {{- end }}

  {{- if (eq (include "splunk-otel-collector.clusterReceiverObjectsPipelineEnabled" .) "true") }}
  transform/add_sourcetype:
    log_statements:
      - context: log
        statements:
          - set(resource.attributes["com.splunk.sourcetype"], Concat(["kube:object:", attributes["k8s.resource.name"]], ""))
  {{- end }}

  resource:
    attributes:
      # TODO: Remove once available in mapping service.
      - action: insert
        key: metric_source
        value: kubernetes
      {{- if .Values.clusterName }}
      - action: upsert
        key: k8s.cluster.name
        value: {{ .Values.clusterName }}
      {{- end }}
      {{- range .Values.extraAttributes.custom }}
      - action: upsert
        key: {{ .name }}
        value: {{ .value }}
      {{- end }}


  {{- if and ( eq ( include "splunk-otel-collector.objectsOrEventsEnabled" . ) "true") .Values.environment }}
  resource/add_environment:
    attributes:
      - action: insert
        key: deployment.environment.name
        value: "{{ .Values.environment }}"
  {{- end }}

  # Set host.name for the Splunk HEC "host" indexed field, which Splunk
  # defines as "the network host from which the event originated"
  # (https://docs.splunk.com/Documentation/Splunk/latest/Data/Aboutdefaultfields).
  # Cluster-scoped data has no originating host; use the node running
  # the cluster receiver as the closest physical device.
  resource/add_cluster_host:
    attributes:
      - action: insert
        key: host.name
        value: "${K8S_NODE_NAME}"

  resource/k8s_cluster:
    attributes:
      # XXX: Added so that Smart Agent metrics and OTel metrics don't map to the same MTS identity
      # (same metric and dimension names and values) after mappings are applied. This would be
      # the case if somebody uses the same cluster name from Smart Agent and OTel in the same org.
      - action: insert
        key: receiver
        value: k8scluster

exporters:
  {{- if or (and (eq (include "splunk-otel-collector.o11yMetricsEnabled" $) "true") (not (and $throughGateway $useEntityEventsForK8sProperties))) (eq (include "splunk-otel-collector.o11yInfraMonEventsEnabled" .) "true") }}
  signalfx:
    ingest_url: {{ include "splunk-otel-collector.o11yIngestUrl" . }}
    {{- if $throughGateway }}
    # Sends k8s property updates through the gateway's http_forwarder.
    api_url: http://{{ include "splunk-otel-collector.fullname" . }}:6060
    {{- else }}
    api_url: {{ include "splunk-otel-collector.o11yApiUrl" . }}
    {{- end }}
    access_token: {{ include "splunk-otel-collector.splunkObservabilityAccessToken" . }}
    timeout: 10s
    {{- if $forwardK8sMetadata }}
    exclude_metrics:
      - metric_name: "**"
    {{- end }}
    {{- if not (eq .Values.distribution "eks/fargate") }}
    disable_default_translation_rules: true
    {{- end}}
  {{- end }}

  {{- if eq (include "splunk-otel-collector.splunkO11yEventsEndpointEnabled" .) "true" }}
  otlp_http/o11y_events:
    logs_endpoint: {{ include "splunk-otel-collector.o11yIngestUrl" . }}/v3/event
    headers:
      "X-SF-TOKEN": "{{ include "splunk-otel-collector.splunkObservabilityAccessToken" . }}"
      "X-Splunk-Instrumentation-Library": o11yevents
  {{- end }}

  {{- if $throughGateway }}
  otlp_grpc:
    endpoint: {{ include "splunk-otel-collector.fullname" . }}:4317
    tls:
      insecure: true
  {{- if $k8sEntityEvents }}
  # Sends k8s entity events to the gateway.
  otlp_grpc/k8s_entities:
    endpoint: {{ include "splunk-otel-collector.fullname" . }}:4317
    tls:
      insecure: true
    # Lets the gateway route these entity events to its entity pipelines.
    headers:
      "X-Splunk-Instrumentation-Library": k8sentities
  {{- end }}
  {{- end }}

  {{- if and (eq (include "splunk-otel-collector.k8sEntitiesEnabled" .) "true") (not $throughGateway) }}
  otlp_http/o11y_entities:
    logs_endpoint: {{ include "splunk-otel-collector.o11yIngestUrl" . }}/v3/event
    headers:
      "X-SF-TOKEN": "{{ include "splunk-otel-collector.splunkObservabilityAccessToken" . }}"
  {{- end }}

  {{- if (eq (include "splunk-otel-collector.platformMetricsEnabled" .) "true") }}
  {{- include "splunk-otel-collector.splunkPlatformMetricsExporter" . | nindent 2 }}
  {{- end }}

  {{- if and (eq (include "splunk-otel-collector.platformLogsViaOtlpEnabled" .) "true") (eq (include "splunk-otel-collector.objectsOrEventsEnabled" .) "true") }}
  {{- include "splunk-otel-collector.otlpPlatformLogsExporter" . | nindent 2 }}
  {{- else if and (eq (include "splunk-otel-collector.platformLogsEnabled" .) "true") (eq (include "splunk-otel-collector.objectsOrEventsEnabled" .) "true") }}
  {{- include "splunk-otel-collector.splunkPlatformLogsExporter" . | nindent 2 }}
  {{- if .Values.clusterReceiver.eventsEnabled }}
    sourcetype: kube:events
  {{- end }}
  {{- end }}

  {{- if and (and (hasPrefix "eks" .Values.distribution) .Values.featureGates.enableEKSApiServerMetrics) (eq (include "splunk-otel-collector.o11yMetricsEnabled" .) "true") }}
  signalfx/histograms:
    ingest_url: {{ include "splunk-otel-collector.o11yIngestUrl" . }}
    api_url: {{ include "splunk-otel-collector.o11yApiUrl" . }}
    access_token: {{ include "splunk-otel-collector.splunkObservabilityAccessToken" . }}
    timeout: 10s
    {{- if not (eq .Values.distribution "eks/fargate") }}
    disable_default_translation_rules: true
    {{- end}}
    send_otlp_histograms: true
  {{- end }}

service:
  telemetry:
    resource:
      attributes:
        - name: service.name
          value: otel-k8s-cluster-receiver
        - name: otelcol.service.mode
          value: clusterReceiver
        {{- if .Values.environment }}
        - name: deployment.environment.name
          value: "{{ .Values.environment }}"
        {{- end }}
        - name: k8s.node.name
          value: "${K8S_NODE_NAME}"
        - name: k8s.pod.name
          value: "${K8S_POD_NAME}"
        - name: k8s.pod.uid
          value: "${K8S_POD_UID}"
        - name: k8s.namespace.name
          value: "${K8S_NAMESPACE}"
         {{- if eq .Values.distribution "eks/fargate" }}
        - name: cloud.platform
          value: aws_eks
        - name: cloud.provider
          value: aws
        {{- end }}
        - name: metric_source
          value: kubernetes
        {{- if .Values.clusterName }}
        - name: k8s.cluster.name
          value: {{ .Values.clusterName }}
        {{- end }}
        {{- range .Values.extraAttributes.custom }}
        - name: {{ .name }}
          value: {{ .value }}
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
                port: 8899
                without_scope_info: true
                without_units: true
                without_type_suffix: true
  extensions:
    - health_check
    {{- if (eq (include "splunk-otel-collector.directO11yOpampEnabled" .) "true") }}
    - opamp/splunk_o11y
    {{- end }}
  {{- if eq .Values.distribution "eks/fargate" }}
    - k8s_observer
  {{- end }}
  pipelines:
    {{- if or (eq (include "splunk-otel-collector.o11yMetricsEnabled" $) "true") (eq (include "splunk-otel-collector.platformMetricsEnabled" $) "true") }}
    # k8s metrics pipeline
    metrics:
      receivers: [k8s_cluster]
      processors:
        - memory_limiter
        - batch
        - transform/k8shpascaletargetref
        {{- if eq (include "splunk-otel-collector.autoDetectClusterName" .) "true" }}
        - resource_detection/k8s_cluster_name
        {{- end }}
        - resource
        {{- if (eq (include "splunk-otel-collector.platformMetricsEnabled" $) "true") }}
        - k8s_attributes/metrics
        {{- if or .Values.splunkPlatform.metricsSourcetype .Values.splunkPlatform.sourcetype }}
        - resource/metrics
        {{- end }}
        {{- end }}
        - resource/k8s_cluster
      exporters:
        {{- if $throughGateway }}
        - otlp_grpc
        {{- else }}
        {{- if (eq (include "splunk-otel-collector.o11yMetricsEnabled" .) "true") }}
        - signalfx
        {{- end }}
        {{- if (eq (include "splunk-otel-collector.platformMetricsEnabled" $) "true") }}
        - splunk_hec/platform_metrics
        {{- end }}
        {{- end }}

    {{- if eq .Values.distribution "eks/fargate" }}
    metrics/eks:
      receivers: [receiver_creator]
      processors:
        - memory_limiter
        - batch
        {{- if eq (include "splunk-otel-collector.autoDetectClusterName" .) "true" }}
        - resource_detection/k8s_cluster_name
        {{- end }}
        - resource
        {{- if (eq (include "splunk-otel-collector.platformMetricsEnabled" $) "true") }}
        - k8s_attributes/metrics
        {{- if or .Values.splunkPlatform.metricsSourcetype .Values.splunkPlatform.sourcetype }}
        - resource/metrics
        {{- end }}
        {{- end }}
      exporters:
        {{- if $throughGateway }}
        - otlp_grpc
        {{- else }}
        {{- if (eq (include "splunk-otel-collector.o11yMetricsEnabled" .) "true") }}
        - signalfx
        {{- end }}
        {{- if (eq (include "splunk-otel-collector.platformMetricsEnabled" $) "true") }}
        - splunk_hec/platform_metrics
        {{- end }}
        {{- end }}
    {{- end }}

    # Pipeline for metrics collected about the collector pod itself.
    metrics/collector:
      receivers: [prometheus/k8s_cluster_receiver]
      processors:
        - memory_limiter
        - batch
        - resource_detection
        {{- if (eq (include "splunk-otel-collector.platformMetricsEnabled" $) "true") }}
        - k8s_attributes/metrics
        {{- end }}
      exporters:
        {{- if $throughGateway }}
        - otlp_grpc
        {{- if $forwardK8sMetadata }}
        - signalfx
        {{- end }}
        {{- else }}
        {{- if (eq (include "splunk-otel-collector.o11yMetricsEnabled" .) "true") }}
        - signalfx
        {{- end }}
        {{- if (eq (include "splunk-otel-collector.platformMetricsEnabled" $) "true") }}
        - splunk_hec/platform_metrics
        {{- end }}
        {{- end }}
    {{- end }}

    {{- if eq (include "splunk-otel-collector.clusterReceiverEventsPipelineEnabled" $) "true" }}
    logs:
      receivers:
        - k8s_events
      processors:
        - memory_limiter
        - batch
        - attributes/drop_event_attrs
        {{- if eq (include "splunk-otel-collector.autoDetectClusterName" .) "true" }}
        - resource_detection/k8s_cluster_name
        {{- end }}
        - resource
        - resource/add_cluster_host
        {{- if .Values.environment }}
        - resource/add_environment
        {{- end }}
        {{- if (eq (include "splunk-otel-collector.platformLogsViaOtlpEnabled" .) "true") }}
        - resource/otlp_platform_logs
        - transform/add_events_sourcetype
        {{- end }}
        - transform/k8sevents
      exporters:
        {{- if (eq (include "splunk-otel-collector.platformLogsViaOtlpEnabled" .) "true") }}
        - {{ include "splunk-otel-collector.otlpPlatformLogsExporterName" . }}
        {{- else if (eq (include "splunk-otel-collector.platformLogsEnabled" .) "true") }}
        - splunk_hec/platform_logs
        {{- end }}
        {{- if eq (include "splunk-otel-collector.splunkO11yEventsEndpointEnabled" .) "true" }}
        - otlp_http/o11y_events
        {{- end }}
    {{- end }}

    {{- if (eq (include "splunk-otel-collector.clusterReceiverObjectsPipelineEnabled" .) "true") }}
    logs/objects:
      receivers:
        - k8s_objects
      processors:
        - memory_limiter
        - batch
        {{- if eq (include "splunk-otel-collector.autoDetectClusterName" .) "true" }}
        - resource_detection/k8s_cluster_name
        {{- end }}
        - resource
        - resource/add_cluster_host
        - transform/add_sourcetype
        {{- if (eq (include "splunk-otel-collector.platformLogsViaOtlpEnabled" .) "true") }}
        - resource/otlp_platform_logs
        {{- end }}
        {{- if .Values.environment }}
        - resource/add_environment
        {{- end }}
      exporters:
      {{- if (eq (include "splunk-otel-collector.platformLogsViaOtlpEnabled" .) "true") }}
        - {{ include "splunk-otel-collector.otlpPlatformLogsExporterName" . }}
      {{- else if (eq (include "splunk-otel-collector.platformLogsEnabled" .) "true") }}
        - splunk_hec/platform_logs
      {{- end }}
      {{- if (eq (include "splunk-otel-collector.splunkO11yEventsEndpointEnabled" .) "true") }}
        - otlp_http/o11y_events
      {{- end }}
    {{- end }}

    {{- if eq (include "splunk-otel-collector.o11yInfraMonEventsEnabled" .) "true" }}
    logs/events:
      receivers:
        - smartagent/kubernetes-events
      processors:
        - memory_limiter
        - batch
        {{- if eq (include "splunk-otel-collector.autoDetectClusterName" .) "true" }}
        - resource_detection/k8s_cluster_name
        {{- end }}
        - resource
        - resource/add_cluster_host
        {{- if .Values.clusterName }}
        - resource/add_event_k8s
        {{- end }}
      exporters:
        - signalfx
    {{- end }}

    {{- if and (and (hasPrefix "eks" .Values.distribution) .Values.featureGates.enableEKSApiServerMetrics) (eq (include "splunk-otel-collector.o11yMetricsEnabled" .) "true") }}
    metrics/histograms:
      receivers:
        - prometheus/kubernetes-apiserver
      processors:
        - memory_limiter
        - batch
        {{- if eq (include "splunk-otel-collector.autoDetectClusterName" .) "true" }}
        - resource_detection/k8s_cluster_name
        {{- end }}
        - resource
        - transform/limit_histogram_buckets
      exporters:
        - signalfx/histograms
    {{- end }}

    {{- if $k8sEntityEvents }}
    logs/k8s_entities:
      receivers:
        - k8s_cluster
      processors:
        - memory_limiter
        - batch
        {{- if eq (include "splunk-otel-collector.autoDetectClusterName" .) "true" }}
        - resource_detection/k8s_cluster_name
        {{- end }}
        - resource
      exporters:
        {{- if $throughGateway }}
        - otlp_grpc/k8s_entities
        {{- else }}
        {{- if .Values.featureGates.enableK8sEntities }}
        - otlp_http/o11y_entities
        {{- end }}
        {{- if $useEntityEventsForK8sProperties }}
        - signalfx
        {{- end }}
        {{- end }}
    {{- end }}

{{- end }}
