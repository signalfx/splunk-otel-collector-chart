# Auto-instrumentation

The process of adding observability code to your application so that it produces telemetry data is known as
instrumentation. There are two main approaches to instrumentation in OpenTelemetry: auto-instrumentation and manual
instrumentation.

Auto-instrumentation

- Usually is the easiest way to setup instrumentation for applications
- OpentTelemetry leverages Kubernetes to implement auto-instrumentation in such a way that your applications can be
  instrumented not by updating the application source code but rather by utilizing Kubernetes resources.
- Supports a subset of instrumentation libraries compared to manual instrumentation

Manual Instrumentation

- Takes more setup effort compared to auto-instrumentation but offers more customizability
- Requires editing application source code to include pre-built OpenTelemetry instrumentation libraries
- Supports more instrumentation libraries and customization of the exported telemetry data compared to
  auto-instrumentation

In particular, auto-instrumentation is useful for applications that use widely popular frameworks and libraries, as
these frameworks often have pre-built instrumentation capabilities already available.

## Steps for setting up auto-instrumentation

### 1. Deploy the Helm Chart with the Operator enabled

- **Operator Deployment (Required)**
  - `operatorcrds.install`: Set to `true` to install the CRDs required by the operator.
    - **Required**: Must be set unless CRDs are pre-installed manually.
  - `operator.enabled`: Set to `true` to enable deploying the operator.
    - **Required**: This configuration is necessary for the operator's deployment within your cluster.

- **TLS Certificate Management (Required)**
  - **Automatically Generate a Self-Signed Certificate with Helm (Default)**
    - `operator.admissionWebhooks.autoGenerateCert.enabled`: Set to `true` to enable Helm to automatically create a self-signed certificate.

  - **Alternative Methods**

    - **Using cert-manager**
      - Use a separately installed cert-manager by setting `operator.admissionWebhooks.certManager.enabled` to `true`.
        - **Use Case**: Ideal for environments already using cert-manager for certificate management.

    - **Provide Your Own Certificate**
      - Ensure both `operator.admissionWebhooks.certManager.enabled` and `operator.admissionWebhooks.autoGenerateCert.enabled` are set to `false`.
      - `operator.admissionWebhooks.cert_file`: Path to your PEM-encoded certificate.
      - `operator.admissionWebhooks.key_file`: Path to your PEM-encoded private key.
      - `operator.admissionWebhooks.ca_file`: Path to your PEM-encoded CA certificate.
        - **Use Case**: Ideal for integrating existing certificates or custom certificate management processes.

- **Deployment Environment (Required)**
  - **Via `values.yaml` (Recommended)**
    - `environment`: Required configuration to set the `deployment.environment.name` resource attribute in exported traces.

  - **Alternative Methods**
    - **Instrumentation Spec**
      - `instrumentation.spec.env`: Use with the `OTEL_RESOURCE_ATTRIBUTES` environment variable to specify the deployment environment.

- **Auto-instrumentation Configuration Overrides (Optional)**
  - **[Default Instrumentation](https://github.com/signalfx/splunk-otel-collector-chart/blob/main/examples/enable-operator-and-auto-instrumentation/rendered_manifests/operator/instrumentation.yaml) Object Deployment**
    - Automatically deploys with `operator.enabled=true`.
    - Supports AlwaysOn Profiling when `splunkObservability.profilingEnabled=true`. When enabled, the chart:
      - Configures the collector's logs pipeline and `splunk_hec/o11y` exporter to forward profiling data to Splunk Observability Cloud.
      - Enable `splunkObservability.profilingMetricsContainerIdEnabled` and Splunk Observability metrics to populate and normalize `container.id` on incoming OTLP metrics. With the default metrics receivers, the gateway handles this when enabled, and the agent handles it otherwise. A nonempty string resource ID takes precedence over the data-point ID. A nonempty string data-point ID is preserved when the resource ID is absent, empty, or a different type. A custom `metrics/<name>` pipeline must not also receive from `otlp`, because Collector receivers fan out to every connected pipeline and would duplicate metrics. The chart rejects that combination when this option is enabled; use a distinct receiver for the custom pipeline or disable this option.
      - With this option enabled, the default metrics pipelines and the agent's default logs pipeline ignore `extraAttributes.custom` entries named `container.id`. This keeps a static ID on forwarded profiling logs from interfering with the gateway's runtime lookup.
      - With this option enabled, the chart-managed Instrumentation uses the Kubernetes Downward API to merge `k8s.pod.uid` into the workload's `OTEL_RESOURCE_ATTRIBUTES`. This applies to newly admitted auto-instrumented pods, including Java pods that set their own resource attributes. The Operator supplies `k8s.container.name`. Recreate existing Java pods after enabling the option.
      - Profiling metrics and logs share the Collector's Kubernetes cache. The metrics lookup keeps the sender's original resource attributes and the resolved `container.id`. For profiling metrics, lookup requires both `k8s.pod.uid` and `k8s.container.name`; a missing UID or container name bypasses lookup, even if a custom pod-association rule could otherwise identify the pod. Other signals can use configured custom association rules. The processor tries pod UID first and reserves `container.id` and `k8s.container.restart_count` for runtime identity, including on forwarding agents that enrich logs with `passthrough: false`. When an expandable mapping name could resolve to either key, the Collector uses its default namespaced label or annotation name.
      - When SCK field renaming is enabled and `keepOtelConvention` is false, the default Observability profiling export keeps `container.id`. Splunk Platform logs continue to use `container_id`.
      - A metric without a valid ID is eligible for Kubernetes lookup when its resource has both `k8s.pod.uid` and `k8s.container.name`. The Collector leaves the ID absent if the pod or named container does not match. If the sender omits `k8s.container.restart_count`, Kubernetes lookup uses the latest known container run. A delayed metric can therefore receive the replacement container's ID. Restart counts can also be reused after node state loss. For exact attribution, use the ID detected by the Java agent or a separately managed runtime injector that sets the runtime-assigned ID in `OTEL_RESOURCE_ATTRIBUTES` before Java starts.
      - Resolving conflicting IDs can split or change Splunk Observability metric time series (MTS). A new container ID after a restart can also create a new MTS. For Splunk Platform metrics, the ID is an exported field or dimension; MTS cardinality applies to the Observability metrics destination.
      - Automatically injects `SPLUNK_PROFILER_ENABLED=true` and `SPLUNK_PROFILER_MEMORY_ENABLED=true` into the Instrumentation CR's global `spec.env`, unless already defined there.
      - To disable profiling for specific languages, override these vars in the per-language env (e.g. `instrumentation.spec.java.env`). See the [partially enable profiling](../examples/enable-operator-and-auto-instrumentation/instrumentation/instrumentation-enable-profiling-partially.yaml) example.
      - To disable profiling globally while keeping the pipeline active, set `SPLUNK_PROFILER_ENABLED=false` and `SPLUNK_PROFILER_MEMORY_ENABLED=false` in `instrumentation.spec.env`.
  - **SecureApp Activation (Optional)**
    - Set `splunkObservability.secureAppEnabled: true` to activate SecureApp for instrumented workloads. When enabled, the chart modifies the Instrumentation CR per language:
      - **Java**: swaps the init-container image to the CSA variant specified in `instrumentation.spec.java.secureAppImage`. The field is stripped before the CR is applied (the OTel Operator does not recognise it).
      - **Node.js**: injects `SPLUNK_SECUREAPP_AGENT_ENABLED=true` into the pod environment. The SecureApp agent is pre-bundled in the standard Node.js image (`v4.7.0+`); no image change is required. The env var is not injected if already set by the user.
      - **Python**: swaps the init-container image to the secureapp variant specified in `instrumentation.spec.python.secureAppImage`. The field is stripped before the CR is applied.

    Example `values.yaml` snippet:
    ```yaml
    splunkObservability:
      secureAppEnabled: true

    instrumentation:
      spec:
        java:
          secureAppImage: ghcr.io/signalfx/splunk-otel-java/splunk-otel-java-csa:v2.28.0
        python:
          secureAppImage: quay.io/signalfx/splunk-otel-instrumentation-python:v2.11.0-secureapp
    ```

    No annotation changes are required — the same `instrumentation.opentelemetry.io/inject-{language}` annotations continue to apply.

  - **Customizing Instrumentation**
    - `instrumentation.spec`: Override values under this parameter to customize the deployed opentelemetry.io/v1alpha1 Instrumentation object.
      - **Examples**
        - [Custom environment span tags](../examples/enable-operator-and-auto-instrumentation/instrumentation/instrumentation-add-custom-environment-span-tag.yaml)
        - [trace sampler](../examples/enable-operator-and-auto-instrumentation/instrumentation/instrumentation-add-trace-sampler.yaml)
        - [enable profiling](../examples/enable-operator-and-auto-instrumentation/instrumentation/instrumentation-enable-profiling.yaml)
        - [partially enable profiling](../examples/enable-operator-and-auto-instrumentation/instrumentation/instrumentation-enable-profiling-partially.yaml)
        - [enable useLabelsForResourceAttributes](../examples/enable-operator-and-auto-instrumentation/instrumentation/instrumentation-enable-use-labels-for-resource-attributes.yaml).

```bash
helm install splunk-otel-collector -f ./my_values.yaml --set operatorcrds.install=true,operator.enabled=true,environment=dev splunk-otel-collector-chart/splunk-otel-collector
```

> **Note:** On **Helm v4**, the default resource mode can fail on first install — see
> [Instrumentation CR Management](#instrumentation-cr-management) for details and workarounds.

### 2. Verify all the OpenTelemetry resources (collector, operator, webhook, instrumentation) are deployed successfully

```bash
kubectl get pods
# NAME                                                            READY   STATUS
# splunk-otel-collector-agent-lfthw                               2/2     Running
# splunk-otel-collector-k8s-cluster-receiver-856f5fbcf9-pqkwg     1/1     Running
# splunk-otel-collector-opentelemetry-operator-56c4ddb4db-zcjgh   2/2     Running

kubectl get validatingwebhookconfiguration
# NAME                                      WEBHOOKS   AGE
# splunk-otel-collector-opentelemetry-operator-admission   3          14m

kubectl get mutatingwebhookconfiguration
# NAME                                      WEBHOOKS   AGE
# splunk-otel-collector-opentelemetry-operator-mutation   3          14m

kubectl get otelinst
# NAME                    AGE   ENDPOINT
# splunk-otel-collector   3s    http://$(SPLUNK_OTEL_AGENT):4317
```

### 3. Instrument application by setting an annotation

Enable instrumentation by adding the `instrumentation.opentelemetry.io/inject-{instrumentation_library}` annotation.
This can be applied to a namespace for all its pods or to individual PodSpec objects, available as part of
Deployment, Statefulset, and other resources.

**Annotation Values:**
- `"true"`: Inject the `Instrumentation` resource from the namespace.
- `"my-instrumentation"`: Use the `Instrumentation` custom resource (CR) instance in the current namespace.
- `"my-other-namespace/my-instrumentation"`: Use the `Instrumentation` CR instance from another namespace.
- `"false"`: Do not inject.

**Annotations for Different Libraries:**

**Java:**

```yaml
instrumentation.opentelemetry.io/inject-java: "true"
```

**NodeJS:**

```yaml
instrumentation.opentelemetry.io/inject-nodejs: "true"
```

**Python:**

```yaml
instrumentation.opentelemetry.io/inject-python: "true"
```

**.NET:**
.NET auto-instrumentation supports Linux on amd64 and arm64. The Operator selects the glibc profiler by default on both architectures.

```yaml
instrumentation.opentelemetry.io/inject-dotnet: "true"
```

For a musl-based application, such as one running on Alpine Linux, also set the runtime annotation. Use the same value on x64 and arm64.

```yaml
instrumentation.opentelemetry.io/otel-dotnet-auto-runtime: "linux-musl-x64"
```

**Go:**
Go auto-instrumentation requires `OTEL_GO_AUTO_TARGET_EXE`. Set via annotation or the Instrumentation resource.

```yaml
instrumentation.opentelemetry.io/inject-go: "true"
instrumentation.opentelemetry.io/otel-go-auto-target-exe: "/path/to/container/executable"
```
_Note: Elevated permissions are automatically set for Go auto-instrumentation._

**Apache HTTPD:**

```yaml
instrumentation.opentelemetry.io/inject-apache-httpd: "true"
```

**Nginx:**

```yaml
instrumentation.opentelemetry.io/inject-nginx: "true"
```

**OpenTelemetry SDK:**

```yaml
instrumentation.opentelemetry.io/inject-sdk: "true"
```

#### Annotation Examples:

**Example 1:**

For a nodejs application, with helm chart installed as:

```bash
helm install splunk-otel-collector --values ~/src/values/my_values.yaml ./helm-charts/splunk-otel-collector --namespace monitoring
```

_Note: The default `Instrumentation` object name matches the helm release name. The default instrumentation name for this example is `splunk-otel-collector`._

If the current namespace is `monitoring`:
- Use any of the following annotations:
  - `"instrumentation.opentelemetry.io/inject-nodejs": "true"`
  - `"instrumentation.opentelemetry.io/inject-nodejs": "splunk-otel-collector"`
  - `"instrumentation.opentelemetry.io/inject-nodejs": "monitoring/splunk-otel-collector"`

If the current namespace is not `monitoring`, like `default` or `my-other-namespace`:
- Use the annotation:
  - `"instrumentation.opentelemetry.io/inject-nodejs": "monitoring/splunk-otel-collector"`

**Example 2:**

For a nodejs application, with helm chart installed as:

```bash
helm install otel-collector --values ~/src/values/my_values.yaml ./helm-charts/splunk-otel-collector --namespace o11y
```

_Note: The default `Instrumentation` object name matches the helm release name. The default instrumentation name for this example is `otel-collector`._

If the current namespace is `o11y`:
- Use any of the following annotations:
  - `"instrumentation.opentelemetry.io/inject-nodejs": "true"`
  - `"instrumentation.opentelemetry.io/inject-nodejs": "otel-collector"`
  - `"instrumentation.opentelemetry.io/inject-nodejs": "o11y/otel-collector"`

If the current namespace is not `o11y`, like `default` or `my-other-namespace`:
- Use the annotation:
  - `"instrumentation.opentelemetry.io/inject-nodejs": "o11y/otel-collector"`

#### Multi-container pods with single instrumentation:

By default, the first container in the pod spec is instrumented. Specify containers with the
`instrumentation.opentelemetry.io/container-names` annotation.

**Example:**

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: my-deployment-with-multiple-containers
spec:
  selector:
    matchLabels:
      app: my-pod-with-multiple-containers
  replicas: 1
  template:
    metadata:
      labels:
        app: my-pod-with-multiple-containers
      annotations:
        instrumentation.opentelemetry.io/inject-java: "true"
        instrumentation.opentelemetry.io/container-names: "myapp,myapp2"
```

#### Multi-container pods with multiple instrumentations:

This is for when `operator.autoinstrumentation.multi-instrumentation` is enabled. Specify containers
for each language using specific annotations like `instrumentation.opentelemetry.io/java-container-names`.

**Example:**

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: my-deployment-with-multi-containers-multi-instrumentations
spec:
  selector:
    matchLabels:
      app: my-pod-with-multi-containers-multi-instrumentations
  replicas: 1
  template:
    metadata:
      labels:
        app: my-pod-with-multi-containers-multi-instrumentations
      annotations:
        instrumentation.opentelemetry.io/inject-java: "true"
        instrumentation.opentelemetry.io/java-container-names: "myapp,myapp2"
        instrumentation.opentelemetry.io/inject-python: "true"
        instrumentation.opentelemetry.io/python-container-names: "myapp3"
```

**NOTES:**
- Go auto-instrumentation **does not** support multi-container pods.
- A container cannot be instrumented with multiple languages.
- The `instrumentation.opentelemetry.io/container-names` annotation will be disregarded if a language container name annotation is set.

### 4. Resource Attributes

By default, instrumentation libraries add resource attributes to the generated spans and metrics. Additionally,
the collector's default configuration enriches spans and metrics with critical resource attributes.
This can cause the number of attributes to exceed the 36-dimension limit imposed by the backend, resulting in metrics being dropped.
Starting with v0.133.0, the chart disables many of the instrumentation library resource attributes to help mitigate this issue.

- Java:
By default, we only enable the following resource providers:
  - `io.opentelemetry.instrumentation.resources.ContainerResourceProvider`
  - `io.opentelemetry.sdk.autoconfigure.EnvironmentResourceProvider`
  - `io.opentelemetry.instrumentation.resources.ProcessResourceProvider`
  And exclude the following attributes: `process.executable.path`, `process.command_args`


  For additional resource providers, please refer to the [Java Resource Providers documentation](https://opentelemetry.io/docs/languages/java/configuration/#resourceprovider)

- .NET:
By default we only enable the following resource provider:
  - `Container` "OTEL_DOTNET_AUTO_CONTAINER_RESOURCE_DETECTOR_ENABLED"

  For additional resource providers, please refer to the [Dotnet Resource Providers documentation](https://opentelemetry.io/docs/zero-code/dotnet/configuration/#resource-detectors)

Example: adding `PROCESSRUNTIME` resource provider to both Java and .NET

Add the following to your `values.yaml`:
```yaml
instrumentation:
  spec:
    dotnet:
      env:
        - name: OTEL_DOTNET_AUTO_PLUGINS
          value: Splunk.OpenTelemetry.AutoInstrumentation.Plugin,Splunk.OpenTelemetry.AutoInstrumentation
        - name: OTEL_DOTNET_AUTO_CONTAINER_RESOURCE_DETECTOR_ENABLED
          value: true
        - name: OTEL_DOTNET_AUTO_RESOURCE_DETECTOR_ENABLED
          value: false
        - name: OTEL_DOTNET_AUTO_PROCESSRUNTIME_RESOURCE_DETECTOR_ENABLED
          value: true
    java:
      env:
        - name: OTEL_JAVA_ENABLED_RESOURCE_PROVIDERS
          value: io.opentelemetry.instrumentation.resources.ContainerResourceProvider,io.opentelemetry.sdk.autoconfigure.EnvironmentResourceProvider,io.opentelemetry.instrumentation.resources.ProcessResourceProvider,io.opentelemetry.instrumentation.resources.ProcessRuntimeResourceProvider

```

Note: If you are pointing your instrumented application directly to the backend (bypassing the collector), or to the Gateway, you may need to enable additional resource providers to ensure that the necessary resource attributes are included in the telemetry data.
For Gateway, you can explicitly add a resoucedetection processor to the spans and metrics pipelines, otherwise you can enable instrumentation library specific resource providers.

### 5. Check out the results at [Splunk Observability APM](https://app.us1.signalfx.com/#/apm)

The trace and metrics data should populate the APM dashboard.To better
visualize this example as a whole, we have also included an image
of what the APM dashboard should look like and a architecture diagram to show
how everything is set up.

## Learn by example

- [OpenTelemetry Operator and Auto-Instrumentation Example Guide](../examples/enable-operator-and-auto-instrumentation/README.md)

## How does auto-instrumentation work?

OpenTelemetry offers auto-instrumentation by using an
[operator](https://kubernetes.io/docs/concepts/extend-kubernetes/operator/)
in a Kubernetes environment. An operator is a method of packaging, deploying, and managing Kubernetes applications.
In the context of setting up observability in a Kubernetes environment, an operator simplifies the management of
application auto-instrumentation, making it easier to gain valuable insights into application performance.

The OpenTelemetry operator relies on
[Custom Resource Definitions (CRDs)](https://github.com/signalfx/splunk-otel-collector-chart/tree/main/helm-charts/splunk-otel-collector/charts/opentelemetry-operator-crds)
to manage auto-instrumentation configurations in Kubernetes.
Ensure the required CRDs are deployed before the operator by configuring `operatorcrds.install=true`.

With this Splunk OTel Collector chart, the
[OpenTelemetry Operator](https://github.com/open-telemetry/opentelemetry-operator#opentelemetry-auto-instrumentation-injection)
can be deployed (by configuring `operator.enabled=true`) to your cluster and start auto-instrumenting your applications.
The chart and operator are two separate applications, but when used together they enable powerful telemetry data
related features for users.

The OpenTelemetry operator implements a
[MutatingAdmissionWebhook](https://kubernetes.io/docs/reference/access-authn-authz/admission-controllers/#mutatingadmissionwebhook)
that allows the operator to modify pod specs when a pod is created or updated. MutatingAdmissionWebhooks are
essentially part of the cluster control-plane, they functionally work by intercepting and modifying requests to the
Kubernetes API server after the request is authorized but before being persisted. MutatingAdmissionWebhooks are required
to be served via HTTPS, which requires valid TLS certificates. By default, Helm generates a self-signed certificate.
Alternatively, install [cert-manager](https://cert-manager.io/docs/installation/) separately or provide your own
certificate.

For our Observability use case, the webhook modifies a pod to inject auto-instrumentation libraries into
the application container.

What does this really look like in practice? Let's describe the Java use case for this. I've deployed the chart with
everything needed to set up auto-instrumentation and I want to instrument my Java application.

- The operator auto-instruments my the application by injecting the Splunk OTel Java library
  (Javaagent) into the application container via an OpenTelemetry init container that copies the Javaagent into a volume
  that is mounted to the application container.
- The operator configures the SDK by injecting environment variables into the application container. The
  JAVA_TOOL_OPTIONS environment variable is used to set the JVM to use the injected Javaagent.

Below is a breakdown of the main and related components involved in auto-instrumentation:

<details>
<summary>Splunk OTel Collector Chart</summary>

- Description
  - A Helm chart used to deploy the collector and related resources.
  - The Splunk OTel Collector Chart is responsible for deploying the Splunk OTel collector (agent and gateway mode) and
    the OpenTelemetry Operator.

</details>

<details>
<summary>OpenTelemetry Operator</summary>

- Description
  - The OpenTelemetry Operator is responsible for setting up auto-instrumentation for Kubernetes pods.
  - The auto-instrumented applications are configured to send data to either a collector agent, collector gateway, or
    Splunk backend ingestion endpoint.
  - Has the capability to a particular kind of OpenTelemetry
    native [collectors](https://github.com/open-telemetry/opentelemetry-collector),
    however using this capability to manage the collectors deployed by the Splunk OTel Collector Chart is not supported.
  - Optionally deployed as a subchart located
    at: https://github.com/open-telemetry/opentelemetry-helm-charts/tree/main/charts/opentelemetry-operator
  - _The OpenTelemetry Operator Chart is owned and maintained by the OpenTelemetry Community, Splunk provides best
    effort support with issues related OpenTelemetry Operator Chart._
  - The OpenTelemetry Operator Docker image only supports Linux and cannot run on Windows nodes.
- Sub-components
  - Admission and mutating webhooks, including ValidatingWebhookConfiguration and MutatingWebhookConfiguration.

</details>

<details>
<summary> Kubernetes Object - opentelemetry.io/v1alpha1 Instrumentation </summary>

- Description
  - A Kubernetes object used to configure auto-instrumentation settings for applications at the namespace or pod level.
- Documentation
  - https://github.com/open-telemetry/opentelemetry-operator/blob/main/docs/api.md#instrumentation

</details>

<details>
<summary>OpenTelemetry SDK</summary>

- Description
  - The SDK is the implementation of the OpenTelemetry API.
  - It's responsible for processing the telemetry data generated by the application and sending it to the configured
    backend.
  - The SDK typically consists of exporters, processors, and other components that handle the data before it is sent to
    the backend.
  - _The OpenTelemetry Operator is owned and maintained by the OpenTelemetry Community, Splunk provides best effort
    support with issues related to the native OpenTelemetry Operator._
- Documentation
  - [OpenTelemetry Tracing SDK](https://opentelemetry.io/docs/reference/specification/trace/sdk/)

</details>

<details>

<summary>OpenTelemetry Instrumentation Libraries</summary>

- Description:
  - OpenTelemetry auto-instrumentation still relies on instrumentation libraries for specific frameworks, libraries, or
    components of your application.
  - These libraries generate telemetry data when your application uses the instrumented components.
  - Splunk, OpenTelemetry, and other vendors produce instrumentation libraries to.
- Documentation
  - https://opentelemetry.io/docs/instrumentation/

</details>

### Instrumentation Libraries

In the table below current instrumentation libraries are listed, if they are supported, and how compatible they are
with Splunk customer content.
_The native OpenTelemetry instrumentation libraries are owned and maintained by the OpenTelemetry Community, Splunk
provides best effort support with issues related to native OpenTelemetry instrumentation libraries._

| Instrumentation Library | Distribution  | Status      | Supported        | Splunk Content Compatibility | Code Repo                                                                            | Image Repo                                                                     |
|-------------------------|---------------|-------------|------------------|------------------------------|--------------------------------------------------------------------------------------|--------------------------------------------------------------------------------|
| java                    | Splunk        | Available   | Yes              | Completely                   | [Link](github.com/signalfx/splunk-otel-java)                                         | ghcr.io/signalfx/splunk-otel-java/splunk-otel-java                             |
| dotnet                  | Splunk        | Coming Soon |                  |                              | [Link](github.com/signalfx/splunk-otel-dotnet)                                       | ghcr.io/signalfx/splunk-otel-dotnet/splunk-otel-dotnet                         |
| nodejs                  | Splunk        | Available   | Yes              | Completely                   | [Link](github.com/signalfx/splunk-otel-nodejs)                                       | ghcr.io/signalfx/splunk-otel-js/splunk-otel-js                                 |
| python                  | Splunk        | Available   | Yes              | Completely                   | [Link](github.com/signalfx/splunk-otel-python)                                       | quay.io/signalfx/splunk-otel-instrumentation-python                           |
| java                    | OpenTelemetry | Available   | Yes              | Mostly                       | [Link](https://github.com/open-telemetry/opentelemetry-java-instrumentation)         | ghcr.io/open-telemetry/opentelemetry-operator/autoinstrumentation-java         |
| dotnet                  | OpenTelemetry | Available   | Yes              | Mostly                       | [Link](https://github.com/open-telemetry/opentelemetry-dotnet-instrumentation)       | ghcr.io/open-telemetry/opentelemetry-operator/autoinstrumentation-dotnet       |
| nodejs                  | OpenTelemetry | Available   | Yes              | Mostly                       | [Link](https://github.com/open-telemetry/opentelemetry-nodejs-instrumentation)       | ghcr.io/open-telemetry/opentelemetry-operator/autoinstrumentation-nodes        |
| python                  | OpenTelemetry | Available   | Needs Validation |                              | [Link](https://github.com/open-telemetry/opentelemetry-python-instrumentation)       | ghcr.io/open-telemetry/opentelemetry-operator/autoinstrumentation-python       |
| apache-httpd            | OpenTelemetry | Available   | Needs Validation |                              | [Link](https://github.com/open-telemetry/opentelemetry-apache-httpd-instrumentation) | ghcr.io/open-telemetry/opentelemetry-operator/autoinstrumentation-apache-httpd |
| nginx                   | OpenTelemetry | Available   | Needs Validation |                              | [Link](https://github.com/open-telemetry/opentelemetry-apache-httpd-instrumentation) | ghcr.io/open-telemetry/opentelemetry-operator/autoinstrumentation-apache-httpd |

### CRD Management

When deploying the operator, the required Custom Resource Definitions (CRDs) must be deployed beforehand.

#### Recommended Approach: Automated CRD Deployment

Set the Helm chart value `operatorcrds.install=true` to allow the chart to handle CRD installation automatically.
By default, the Splunk chart installs only the Instrumentation CRD via a local subchart, available at [opentelemetry-operator-crds](https://github.com/signalfx/splunk-otel-collector-chart/tree/main/helm-charts/splunk-otel-collector/charts/opentelemetry-operator-crds).
_Please note, helm will not update or delete these CRDs after initial install as noted in their [documentation](https://helm.sh/docs/chart_best_practices/custom_resource_definitions/#some-caveats-and-explanations)._

#### Alternative Approach: Manual CRD Deployment

If you prefer to manage CRD deployment manually, apply the CRD using the command below before installing the Helm chart:

```bash
curl -sL https://raw.githubusercontent.com/signalfx/splunk-otel-collector-chart/main/helm-charts/splunk-otel-collector/charts/opentelemetry-operator-crds/crds/opentelemetry.io_instrumentations.yaml | kubectl apply -f -
```

You can also use below helm template command to get the CRD yaml from the helm chart. This method can be helpful in keeping CRDs in-sync with the version bundled with our helm chart.

```bash
helm template splunk-otel-collector-chart/splunk-otel-collector --include-crds \
--set="splunkObservability.realm=us0,splunkObservability.accessToken=xxxxxx,clusterName=my-cluster,operatorcrds.install=true" \
| yq e '. | select(.kind == "CustomResourceDefinition")' \
| kubectl apply -f -
```

#### CRD Updates

With Helm v3.0 and later, CRDs created by this chart are not updated automatically. To update CRDs, you must apply the updated CRD definitions manually.
Refer to the [Helm Documentation on CRDs](https://helm.sh/docs/chart_best_practices/custom_resource_definitions/) for more details.

#### CRD Cleanup

When uninstalling this chart, the OpenTelemetry CRDs are not removed automatically. To delete them manually, use the following command:

```bash
kubectl delete crd instrumentations.opentelemetry.io
```

_These commands apply to the Instrumentation CRD installed by this chart (e.g. with `operatorcrds.install=true`). If you installed other OpenTelemetry CRDs from upstream (such as OpenTelemetryCollector or OpAMPBridge), delete those separately in the same way: `kubectl delete crd <crd-name>`._

You can also use below combination of helm and kubectl command to delete CRDs.

```bash
helm template splunk-otel-collector-chart/splunk-otel-collector --include-crds \
--set="splunkObservability.realm=us0,splunkObservability.accessToken=xxxxxx,clusterName=my-cluster,operatorcrds.install=true" \
| yq e '. | select(.kind == "CustomResourceDefinition")' \
| kubectl delete --dry-run=client -f -
```

### Instrumentation CR Management

The Instrumentation Custom Resource (CR) tells the operator which applications to instrument and
how (languages, exporters, propagators, etc.). When `operator.enabled=true`, the chart registers
[admission webhooks](https://kubernetes.io/docs/reference/access-authn-authz/extensible-admission-controllers/)
that validate and default the Instrumentation CR, and inject auto-instrumentation init containers
into Pods.

#### Disabling the Instrumentation CR

Set `instrumentation.enabled=false` to skip deploying the CR entirely. This is useful if you
want to manage the CR outside of Helm (e.g. via GitOps or `kubectl apply`).

#### Recommended: Installation Job

We recommend enabling the installation Job. It deploys the CR via a Kubernetes Job that
handles webhook readiness automatically — no manual workarounds needed regardless of Helm
version. The Job:

1. Waits for the operator Deployment to become `Available`.
2. Applies the CR via `kubectl apply`.
3. Retries automatically (up to `backoffLimit`) if the apply fails.

Enable it by adding `--set instrumentation.installationJob.enabled=true` to your
`helm install` / `helm upgrade` command.

```bash
helm install splunk-otel-collector \
  -f ./my_values.yaml \
  --set operatorcrds.install=true,operator.enabled=true,environment=dev \
  --set instrumentation.installationJob.enabled=true \
  splunk-otel-collector-chart/splunk-otel-collector
```

- Works reliably across Helm v3 and v4.
- On upgrade, patches the CR in-place (via `kubectl apply`).
- Requires the `registry.k8s.io/kubectl` image to be pullable in your cluster.
- On uninstall, the CR is **not** deleted by Helm — see [Uninstall cleanup](#uninstall-cleanup-job-mode) below.

> **Note:** The operator's current readiness probe may pass before the webhook TLS listener
> is fully accepting connections. The Job's retry mechanism (`backoffLimit`) covers this gap.
> This will be fully resolved when the operator ships a webhook-aware readiness check
> ([opentelemetry-operator#4778](https://github.com/open-telemetry/opentelemetry-operator/pull/4778)).

| Value | Default | Description |
|---|---|---|
| `instrumentation.installationJob.enabled` | `false` | Enable Job-based CR deployment. |
| `instrumentation.installationJob.image.repository` | `registry.k8s.io/kubectl` | Official kubectl image (distroless). |
| `instrumentation.installationJob.image.tag` | `v1.35.1` | Image tag — should match your cluster version. |
| `instrumentation.installationJob.backoffLimit` | `6` | Maximum retries before the Job is marked failed. |
| `instrumentation.installationJob.resources` | `{requests: {cpu: 100m, memory: 128Mi}, limits: {cpu: 100m, memory: 128Mi}}` | Resource requests/limits applied to **both** the `wait-operator` init container and the `apply-cr` container. |

---

#### Uninstall cleanup (job mode)

When using the installation Job, the CR is not managed by Helm's lifecycle. Delete it
**before** uninstalling so the CRD still exists:

```bash
kubectl delete otelinst <release-name>-splunk-otel-collector -n <namespace>
helm uninstall <release-name> -n <namespace>
```

If the CRD is already gone, remove the finalizer first:

```bash
kubectl patch otelinst <release-name>-splunk-otel-collector -n <namespace> \
  --type=merge -p '{"metadata":{"finalizers":null}}'
kubectl delete otelinst <release-name>-splunk-otel-collector -n <namespace>
```

> **Note:** Successful Jobs are cleaned up automatically. Failed Jobs are **not** removed
> by `helm uninstall` (Helm hooks are not part of the release). They are cleaned up on the next
> `helm install` or `helm upgrade`. To manually remove a failed Job:
> ```bash
> kubectl delete job <release-name>-splunk-otel-collector-inst-hook -n <namespace>
> ```

---

#### Resource mode (default)

Without the installation Job, the CR is deployed as a regular Helm resource. This is simpler but
has Helm-version-dependent behavior on first install:

- **Helm v3** — the CR is applied before webhook configurations are registered, so it skips
  webhook validation. Functionally correct — defaults are filled in on the next `helm upgrade`.
- **Helm v4** — webhook configurations are
  [registered first](https://github.com/helm/helm/blob/v4.1.1/pkg/release/v1/util/kind_sorter.go),
  and since the operator is not ready yet (`failurePolicy: Fail`), **`helm install` will fail**.

If you cannot use the installation Job, use a two-step install:

```bash
# Step 1: deploy without the CR.
# Helm v4: use --wait=watcher (the default --wait only waits for hooks).
# Helm v3: use --wait (it already waits for all resources).
helm install splunk-otel-collector --wait=watcher \
  -f ./my_values.yaml \
  --set operatorcrds.install=true,operator.enabled=true \
  --set instrumentation.enabled=false \
  splunk-otel-collector-chart/splunk-otel-collector
```

> **Webhook readiness caveat:** The operator's readiness probe currently passes before the
> webhook TLS listener is fully accepting connections, so `--wait` alone may not be enough.
> If step 2 fails, verify the webhook is ready before retrying:
>
> ```bash
> until kubectl apply --dry-run=server -f - <<'EOF' 2>/dev/null
> apiVersion: opentelemetry.io/v1alpha1
> kind: Instrumentation
> metadata:
>   name: webhook-check
> spec:
>   exporter:
>     endpoint: http://localhost:4317
> EOF
> do
>   echo "Waiting for webhook to accept connections..."
>   sleep 10
> done
> echo "Webhook is ready!"
> ```
>
> This extra check will no longer be needed once the operator ships a webhook-aware
> readiness probe
> ([opentelemetry-operator#4778](https://github.com/open-telemetry/opentelemetry-operator/pull/4778)).

```bash
# Step 2: enable the CR (webhook is now ready).
helm upgrade --install splunk-otel-collector \
  -f ./my_values.yaml \
  --set operatorcrds.install=true,operator.enabled=true,environment=dev \
  splunk-otel-collector-chart/splunk-otel-collector
```

- `helm uninstall` deletes the CR automatically.
- On upgrade, Helm patches the CR in-place.

---

### TLS Certificate Requirement for Kubernetes Operator Webhooks

In Kubernetes, the API server communicates with operator webhook components over HTTPS, which requires a valid TLS certificate that the API server trusts. The operator supports several methods for configuring the required certificate, each with different levels of complexity and security.

---

#### 1. **Using a Self-Signed Certificate Generated by the Chart**

This is the default and simplest method for generating a TLS certificate. It automatically creates a self-signed certificate for the webhook, making it suitable for internal environments or testing purposes. However, it may not be trusted by clients outside your cluster.

**Note**: The following settings are the chart defaults. You only need to change them if your environment requires different certificate management.

```yaml
operator:
  admissionWebhooks:
    autoGenerateCert:
      enabled: true
      recreate: false
      certPeriodDays: 3650
    certManager:
      enabled: false
```

- Setting `operator.admissionWebhooks.certManager.enabled` to `false` and `operator.admissionWebhooks.autoGenerateCert.enabled` to `true` ensures that Helm generates a self-signed TLS certificate.
- Helm generates a self-signed certificate that is valid for **10 years** (3650 days) and stores it in a Kubernetes Secret for the operator webhook. The validity period can be adjusted using `operator.admissionWebhooks.autoGenerateCert.certPeriodDays`.
- By default, the certificate is **reused across upgrades** (`recreate: false`). This means upgrades are fast and do not trigger unnecessary operator pod restarts.

##### Certificate rotation (`recreate: true`)

Setting `recreate: true` regenerates the CA and certificate on every `helm upgrade`.
You **must** pair this with `operator.manager.rolling: true` so the pod restarts and loads
the new certificate; otherwise the running pod serves the old cert while the webhook
configuration already references the new CA, causing `x509: certificate signed by unknown
authority` errors.

With the default `certPeriodDays: 3650` (10 years), rotation is unnecessary for most
deployments. If your security policy requires it, set:

```yaml
operator:
  manager:
    rolling: true
  admissionWebhooks:
    autoGenerateCert:
      recreate: true
      certPeriodDays: 365   # or your required maximum validity period
```

> **Note:** `rolling: true` forces a pod restart on **every** `helm upgrade`, even when the
> certificate has not changed. For cert-change-only restarts, consider using
> [cert-manager](#2-using-a-cert-manager-certificate) instead.

---

#### 2. **Using a cert-manager Certificate**

Using cert-manager offers automatic certificate renewal and more control over certificate management. cert-manager
must be installed separately before the Splunk OpenTelemetry Collector chart is configured to use it.

If cert-manager is not already managed in your cluster, install it by following the official
[cert-manager installation documentation](https://cert-manager.io/docs/installation/helm/). For example:

```bash
helm repo add jetstack https://charts.jetstack.io
helm repo update jetstack

helm upgrade --install cert-manager jetstack/cert-manager \
  --namespace cert-manager \
  --create-namespace \
  --set crds.enabled=true \
  --wait
```

After cert-manager is ready, configure the operator to use it instead of Helm-generated certificates:

```yaml
operator:
  admissionWebhooks:
    autoGenerateCert:
      enabled: false
    certManager:
      enabled: true
```

---

#### 3. **Using a Custom Externally Generated Certificate**

For full control, you can use an externally generated certificate. This is suitable if you already have a certificate issued by a trusted CA or have specific security requirements.

**Configuration:**
- Set both `operator.admissionWebhooks.certManager.enabled` and `operator.admissionWebhooks.autoGenerateCert.enabled` to `false`.
- Provide the paths to your certificate (`certFile`), private key (`keyFile`), and CA certificate (`caFile`) in the values.

**Example:**
```yaml
operator:
  admissionWebhooks:
    certManager:
      enabled: false
    autoGenerateCert:
      enabled: false
    certFile: /path/to/cert.crt
    keyFile: /path/to/cert.key
    caFile: /path/to/ca.crt
```

This method allows you to use a certificate that is trusted by external systems, such as certificates issued by a corporate CA.

---

For more advanced use cases, refer to the [official Helm chart documentation](https://github.com/open-telemetry/opentelemetry-helm-charts/blob/main/charts/opentelemetry-operator/values.yaml) for detailed configuration options and scenarios.

### Troubleshooting the Operator

#### General Debugging Steps
In the following steps, the "operator namespace" refers to the namespace where the operator is deployed,
which is the same namespace as the chart. The "API server namespace" usually defaults to `kube-system`,
but this may vary depending on your Kubernetes distribution. If a namespace parameter is not explicitly
provided, assume it refers to the operator or chart's namespace.

- Check the logs for the operator to identify any issues:
  ```bash
  kubectl logs -l app.kubernetes.io/name=operator
  ```
- The operator webhooks must communicate with the Kubernetes API server. Errors related to webhook usage can often be found in the API server logs:
  - For self-managed clusters, check logs directly:
    ```bash
    kubectl logs -n <apiserver-namespace> -l component=kube-apiserver
    ```
  - For managed clusters, follow the platform-specific steps to enable and view API server logs:
    - [AKS: Monitor Logs](https://learn.microsoft.com/en-us/azure/aks/monitor-aks?tabs=cilium)
    - [EKS: Enable or Disable Control Plane Logs](https://docs.aws.amazon.com/eks/latest/userguide/control-plane-logs.html)
    - [GKE: View Logs](https://cloud.google.com/kubernetes-engine/docs/how-to/view-logs)
    - [OpenShift: Logging and Monitoring](https://docs.openshift.com/container-platform/latest/logging/cluster-logging.html)
- If using cert-manager for TLS certificates, check its pods and logs for issues:
  ```bash
  kubectl get pods -n cert-manager -l app.kubernetes.io/instance=cert-manager
  kubectl logs -n cert-manager -l app.kubernetes.io/instance=cert-manager,app.kubernetes.io/component=controller
  kubectl logs -n cert-manager -l app.kubernetes.io/instance=cert-manager,app.kubernetes.io/component=cainjector
  kubectl logs -n cert-manager -l app.kubernetes.io/instance=cert-manager,app.kubernetes.io/component=webhook
  ```
- **Verify Webhook Configurations**:
  Check `MutatingWebhookConfiguration` and `ValidatingWebhookConfiguration`:
  ```bash
  kubectl get mutatingwebhookconfiguration
  kubectl get validatingwebhookconfiguration
  ```
- **Inspect Network Policies**:
  Ensure there are no network policies blocking communication between the namespace where the operator
  resides and the namespace where the Kubernetes apiserver resides.
  ```bash
  kubectl get networkpolicy -n <operator-namespace>
  kubectl get networkpolicy -n <apiserver-namespace>
  ```
#### Checking Operator <-> API Server Connectivity steps
Test Operator to API Server Connection
1. Create a `busybox` pod in the Operator's namespace:
   ```bash
   kubectl run busybox-test --rm -it --restart=Never -n <operator-namespace> --image=busybox -- /bin/sh
   ```
2. Enter the `busybox` pod:
   ```bash
   kubectl exec -it busybox-test -n <operator-namespace> -- /bin/sh
   ```
3. Attempt to contact the API Server:
   ```bash
   wget --spider https://kubernetes.default.svc
   ```
4. If the connection fails, investigate:
  - Network policies in the Operator's namespace.
  - Service account permissions.

Test API Server to Operator Webhook Connection
1. Create a `busybox` pod in the API Server's namespace:
   ```bash
   kubectl run busybox-test --rm -it --restart=Never -n <apiserver-namespace> --image=busybox -- /bin/sh
   ```
2. Enter the `busybox` pod:
   ```bash
   kubectl exec -it busybox-test -n <apiserver-namespace> -- /bin/sh
   ```
3. Attempt to contact the Operator's webhook:
   ```bash
   wget --spider http://<operator-webhook-service>.<operator-namespace>.svc.cluster.local
   ```
4. If the connection fails, investigate:
  - The `Service` and `Endpoints` for the Operator webhook.
  - Network policies in the Operator's namespace.

### Known Issues

**Custom Network Policies or Security Layers**
- **Cause:** Tools like Calico, Cilium, or custom firewalls may block communication between the API
  server and the operator webhook.
- **Resolution:**
  - Before reaching out to Splunk Support, consult with your infrastructure or platform
  team who set up your cluster. They may have implemented custom network policies or security layers
  that could be affecting communication.
  - If you are using networking or security solutions from a third-party Kubernetes solution provider,
    be aware that these may include configurations or custom CRDs that can impact this operator's
    functionality. Since these configurations vary widely per provider, we cannot provide specific
    guidance for every product here. We recommend reviewing the providers configurations, CRD definitions,
    and deployed CRD instances in your cluster to identify any settings related to networking or
    security that might interfere with communication between the operator and the Kubernetes API server.
     ```bash
     kubectl get crds
     kubectl get <crd-name> --all-namespaces
     kubectl get <crd-name> -n <namespace> -o yaml
     ```

**[EKS/Cilium] API Server Error: "No endpoints available for service 'splunk-otel-collector-operator-webhook'"**
- **Cause:** This is a general known issue in setups where the Kubernetes control plane cannot communicate
  with admission webhooks, such as the operator's webhook, in other namespaces. This occurs because
  the customer has deployed a custom networking solution (e.g., Cilium in overlay mode) that restricts
  the expected communication between the control plane and webhooks that are not a part of the control
  plane. The issue is not caused by the operator itself but by the limitations of the custom networking configuration.
- **Resolution:**
  - **Solution 1: Enable ENI Mode in Cilium**
    - Update the AWS Cilium setup to use ENI mode. This configuration allows the control plane to communicate
      with webhooks in other namespaces. Refer to the [Cilium ENI Documentation](https://docs.cilium.io/en/stable/gettingstarted/eni/).
  - **Solution 2: Run the Operator in Host Network Mode**
    - Modify the `splunk-otel-collector-chart` Helm chart values to enable host network mode for the operator:
      ```yaml
      operator:
        hostNetwork: true
      ```
    - Apply the updated Helm chart configuration and redeploy the operator.
    - **Note:** While this workaround resolves the issue, running the operator in host network mode is
      considered a less secure practice and thus the 1st solution would be more favorable for security.

- **Related Links:**
  - [Cilium Issue #21959 How to use an admission webhook with Cilium?](https://github.com/cilium/cilium/issues/21959)
  - [OpenTelemetry Operator Issue #2260 Webhook "address is not allowed" when creating an Instrumentation on EKS](https://github.com/open-telemetry/opentelemetry-operator/issues/2260)
  - [Cilium Issue  #30111 EKS Cilium in Overlay with ALB and webhooks: Address is not allowed](https://github.com/cilium/cilium/issues/30111)

**[GKE Private Cluster] Webhook timeout: "context deadline exceeded"**
- **Cause:** On GKE private clusters, the default firewall rules only allow the
  control plane to reach nodes on TCP ports **443** and **10250**. The operator webhook
  pod listens on port **9443**, which is blocked by default. This causes webhook
  calls to time out when creating the Instrumentation resource.
- **Resolution:** Add a GCP firewall rule allowing the control plane to reach
  TCP port 9443 on cluster nodes. Follow the instructions in the GKE
  documentation:
  [Add firewall rules for specific use cases](https://docs.cloud.google.com/kubernetes-engine/docs/how-to/latest/network-isolation#add_firewall_rules).

### Documentation Resources

- https://developers.redhat.com/devnation/tech-talks/using-opentelemetry-on-kubernetes
- https://github.com/open-telemetry/opentelemetry-operator/blob/main/README.md
- https://github.com/open-telemetry/opentelemetry-operator/blob/main/docs/api.md#instrumentation
- https://github.com/open-telemetry/opentelemetry-operator/blob/main/README.md#opentelemetry-auto-instrumentation-injection
- https://github.com/open-telemetry/opentelemetry-operator/blob/main/README.md#use-customized-or-vendor-instrumentation
