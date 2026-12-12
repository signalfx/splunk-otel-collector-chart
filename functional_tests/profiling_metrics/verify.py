"""Run from the repository root with: python3 functional_tests/profiling_metrics/verify.py /path/to/otelcol.

Requires Helm with the chart dependencies installed, yq, and the chart's Collector build.
"""
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time
from urllib.error import URLError
from urllib.request import Request, urlopen


IDENTITY = {
    "k8s.pod.uid": "same-pod",
    "k8s.container.name": "app",
    "k8s.container.restart_count": "0",
}
CASES = {
    # The pod, container name, and count match before and after a kubelet state loss.
    # A buffered point from the old run keeps its ID even when the new run reuses zero.
    "replacement": ("new-id", None, "new-id", None),
    "delayed-before-reset": ("old-id", None, "old-id", None),
    "unknown-run-with-reset-count": (None, None, "lookup-id", None),
    "conflicting-point-id": ("new-id", "conflict", "new-id", None),
    "duplicate-point-id": ("new-id", "new-id", "new-id", None),
    "point-only-id": (None, "point-id", None, "point-id"),
    "empty-resource-with-point-id": ("", "point-id", None, "point-id"),
    "numeric-resource-with-point-id": (42, "point-id", None, "point-id"),
    "numeric-point-id": (None, 42, "lookup-id", None),
    "empty-point-id": (None, "", "lookup-id", None),
    "missing-pod-uid": (None, None, None, None),
    "numeric-pod-uid": (None, None, None, None),
    "missing-container-name": (None, None, None, None),
    "empty-container-name": (None, None, None, None),
    "mixed-known": (None, "point-id", None, "point-id"),
    "mixed-missing": (None, None, "lookup-id", None),
    "sender-snapshot-key": (None, None, "lookup-id", None),
    "lookup-miss": (None, None, None, None),
}

SNAPSHOT_KEY = "splunk.profiling.original_resource_attributes"
IDENTITY_OVERRIDES = {
    "missing-pod-uid": {"k8s.pod.uid": None},
    "numeric-pod-uid": {"k8s.pod.uid": 42},
    "missing-container-name": {"k8s.container.name": None},
    "empty-container-name": {"k8s.container.name": ""},
    "sender-snapshot-key": {SNAPSHOT_KEY: "sender-value"},
    "lookup-miss": {"test.lookup.skip": "true"},
}


def attributes(values):
    return [
        {"key": key, "value": {"intValue": str(value)} if isinstance(value, int) else {"stringValue": value}}
        for key, value in values.items() if value is not None
    ]


def input_metrics():
    resources = []
    for name, (resource_id, point_id, _, _) in CASES.items():
        point = {"asInt": "1", "timeUnixNano": str(time.time_ns()),
                 "attributes": attributes({"test.case": name, "container.id": point_id})}
        if name == "mixed-missing":
            resources[-1]["scopeMetrics"][0]["metrics"][0]["gauge"]["dataPoints"].append(point)
            continue
        labels = {**IDENTITY, **IDENTITY_OVERRIDES.get(name, {}), "container.id": resource_id}
        resources.append({
            "resource": {"attributes": attributes(labels)},
            "scopeMetrics": [{"metrics": [{"name": "jvm.memory.used", "gauge": {"dataPoints": [point]}}]}],
        })
    return {"resourceMetrics": resources}


def rendered_config(mode):
    rendered = subprocess.check_output([
        "helm", "template", "test", "helm-charts/splunk-otel-collector",
        "-f", "unittests/values/basic.yaml", "--set", f"gateway.enabled={str(mode == 'gateway').lower()}",
        "--set", "splunkObservability.profilingEnabled=true",
        "--set", "splunkObservability.profilingMetricsContainerIdEnabled=true",
        "--set", "extraAttributes.custom[0].name=container.id",
        "--set-string", "extraAttributes.custom[0].value=static-id",
        "--set", "extraAttributes.custom[1].name=test.custom",
        "--set-string", "extraAttributes.custom[1].value=preserved",
        "--show-only", f"templates/configmap-{mode}.yaml",
    ])
    return json.loads(subprocess.check_output(["yq", "-o=json", ".data.relay | from_yaml"], input=rendered))


def check(mode, collector, directory):
    rendered = rendered_config(mode)
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]

    output = directory / f"{mode}.jsonl"
    pipelines = rendered["service"]["pipelines"]
    intake = pipelines["metrics/profiling_ingest"]
    lookup = pipelines["metrics/profiling_lookup"]
    lookup_processors = lookup["processors"]
    lookup = {**lookup, "processors": ["transform/test_lookup" if name == "k8s_attributes" else name
                                       for name in lookup_processors]}
    receivers = [name for name in pipelines["metrics"]["receivers"] if name in rendered["connectors"]]
    # Include the downstream resource processors that can modify the sender's attributes.
    resource_processors = [name for name in pipelines["metrics"]["processors"] if name.split("/")[0] == "resource"]
    processors = {name: rendered["processors"][name] for name in intake["processors"] + lookup_processors + resource_processors
                  if name != "k8s_attributes"}
    # Stand in for Kubernetes enrichment. Kind coverage exercises the real processor.
    processors["transform/test_lookup"] = {"metric_statements": [{"context": "resource", "statements": [
        'set(resource.attributes["container.id"], "lookup-id") where resource.attributes["test.lookup.skip"] != "true"',
        'set(resource.attributes["test.lookup.only"], "strip")',
    ]}]}
    config = directory / f"{mode}.json"
    config.write_text(json.dumps({
        "receivers": {"otlp": {"protocols": {"http": {"endpoint": f"127.0.0.1:{port}"}}}},
        "processors": processors,
        "exporters": {"file": {"path": str(output), "flush_interval": "100ms"}},
        "connectors": {name: rendered["connectors"][name] for name in receivers},
        "service": {"pipelines": {
            "metrics/profiling_ingest": intake,
            "metrics/profiling_lookup": lookup,
            "metrics": {"receivers": receivers, "processors": resource_processors, "exporters": ["file"]},
        }},
    }))
    request = Request(
        f"http://127.0.0.1:{port}/v1/metrics",
        data=json.dumps(input_metrics()).encode(),
        headers={"Content-Type": "application/json"},
    )
    log = directory / f"{mode}.log"
    with log.open("w") as stream, subprocess.Popen(
        [collector, "--config", str(config)], stdout=stream, stderr=subprocess.STDOUT,
        env={**os.environ, "K8S_NODE_NAME": "test-node"},
    ) as process:
        try:
            for _ in range(100):
                if process.poll() is not None:
                    raise RuntimeError(log.read_text())
                try:
                    with urlopen(request, timeout=1) as response:
                        assert response.status == 200
                    break
                except URLError:
                    time.sleep(0.1)
            else:
                raise RuntimeError(log.read_text())
        finally:
            if process.poll() is None:
                process.terminate()

    def read_attributes(obj):
        return {attr["key"]: next(iter(attr["value"].values()), None) for attr in obj.get("attributes", [])}

    received = {}
    for line in output.read_text().splitlines():
        for resource in json.loads(line)["resourceMetrics"]:
            resource_attributes = read_attributes(resource["resource"])
            assert resource_attributes["test.custom"] == "preserved"
            assert "test.lookup.only" not in resource_attributes, resource_attributes
            for point in resource["scopeMetrics"][0]["metrics"][0]["gauge"]["dataPoints"]:
                point_attributes = read_attributes(point)
                name = point_attributes["test.case"]
                assert resource_attributes.get(SNAPSHOT_KEY) == IDENTITY_OVERRIDES.get(name, {}).get(SNAPSHOT_KEY)
                if CASES[name][2] is None:
                    assert "container.id" not in resource_attributes, (mode, name, resource_attributes)
                assert name not in received, (mode, name)
                received[name] = (resource_attributes.get("container.id"), point_attributes.get("container.id"))
    assert received == {name: expected[2:] for name, expected in CASES.items()}, (mode, received)
    print(f"{mode}: {len(received)} container ID cases passed")


if __name__ == "__main__":
    collector = str(Path(sys.argv[1]).resolve())
    with tempfile.TemporaryDirectory() as path:
        for mode in ("agent", "gateway"):
            check(mode, collector, Path(path))
