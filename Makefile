include ./Makefile.common

##@ General
# The general settings and variables for the project

# TODO: Move CHART_FILE_PATH and VALUES_FILE_PATH here, currently set in multiple places
# The version of the splunk-otel-collector chart
VERSION := $(shell grep "^version:" helm-charts/splunk-otel-collector/Chart.yaml | awk '{print $$2}')

## Location for GO resources
ifeq (,$(shell go env GOBIN))
GOBIN=$(shell go env GOPATH)/bin
else
GOBIN=$(shell go env GOBIN)
endif

## Location to install dependencies to
LOCALBIN ?= $(shell pwd)/bin
export PATH := $(if $(filter /%,$(LOCALBIN)),$(LOCALBIN),$(CURDIR)/$(LOCALBIN)):$(PATH)
$(LOCALBIN):
	mkdir -p $(LOCALBIN)
CHLOGGEN ?= $(TOOLS_BIN_DIR)/chloggen

FIND_MOD_ARGS=-type f -name "go.mod"
TO_MOD_DIR=dirname {} \; | sort | egrep  '^./'
ALL_MODS := $(shell find . $(FIND_MOD_ARGS) -exec $(TO_MOD_DIR))

# The help target as provided
.PHONY: help
help: ## Display Makefile help information for all actions
	@awk 'BEGIN {FS = ":.*##"; \
                 printf "\nUsage:\n  make \033[36m<target>\033[0m\n"} \
          /^[a-zA-Z_0-9-]+:.*?##/ { printf "  \033[36m%-15s\033[0m %s\n", $$1, $$2 } \
          /^##@/ { printf "\n\033[1m%s\033[0m\n", substr($$0, 5) }' \
          $(MAKEFILE_LIST)

##@ Initialization
# Tasks for setting up the project environment

.PHONY: install-tools
install-tools: ## Install tools (macOS/Linux)
	LOCALBIN="$(LOCALBIN)" GOBIN="$(LOCALBIN)" ci_scripts/install-tools.sh || exit 1
	$(MAKE) goinstall-tools

.PHONY: install-helm
install-helm: ## Install the pinned Helm version locally
	LOCALBIN="$(LOCALBIN)" bash ci_scripts/install-helm.sh

.PHONY: install-chloggen
install-chloggen: $(CHLOGGEN) ## Install chloggen tool (used by CI)

##@ Build
# Tasks related to building the Helm chart

.PHONY: check-helm-version
check-helm-version: ## Check Helm matches the version used by CI
	@expected=$${HELM_VERSION:-$$(bash ci_scripts/helm-version.sh)} || exit 1; \
	actual=$$(helm version --template='{{ .Version }}' 2>/dev/null) || actual=unavailable; \
	if [ "$$actual" != "$$expected" ]; then \
		printf 'Expected Helm %s, found %s (%s).\nRun "make install-helm" to sync with this branch.\n' \
			"$$expected" "$$actual" "$$(command -v helm || echo 'not found')" >&2; \
		exit 1; \
	fi

.PHONY: dep-update
dep-update: check-helm-version ## Fetch Helm chart dependency repositories, build the Helm chart with the dependencies specified in the Chart.yaml
	@{ \
	DIR=helm-charts/splunk-otel-collector ;\
	LOCK_FILE=$$DIR/Chart.lock ;\
	if [ -f "$$LOCK_FILE" ] ; then \
		echo "Removing existing Chart.lock file..."; \
		rm -f "$$LOCK_FILE" || exit 1; \
	fi ;\
	if ! (helm repo list | grep -q open-telemetry) ; then \
		helm repo add open-telemetry https://open-telemetry.github.io/opentelemetry-helm-charts || exit 1; \
	fi ;\
	helm repo update open-telemetry || exit 1; \
	if ! (helm repo list | awk '{print $$1}' | grep -qx splunk-otel-db2) ; then \
		helm repo add splunk-otel-db2 https://signalfx.github.io/splunk-otel-db2 || exit 1; \
	fi ;\
	helm repo update splunk-otel-db2 || exit 1; \
	DEP_STATUS=$$(helm dependencies list $$DIR) || { echo "Error: helm dependencies list failed"; exit 1; } ;\
	if echo "$$DEP_STATUS" | grep -qE 'missing|wrong version' ; then \
		echo "Dependencies need updating..."; \
		helm dependencies update $$DIR || exit 1; \
	else \
		echo "All dependencies are up to date."; \
	fi ;\
	if [ -f "$$LOCK_FILE" ] ; then \
		echo "Removing Chart.lock file post-update..."; \
		rm -f "$$LOCK_FILE" || exit 1; \
	fi ;\
	}

# Example Usage:
#		make render
#		make render VALUES="extra-values.yaml"
#		make render VALUES="values1.yaml values2.yaml"
.PHONY: render
render: dep-update ## Render the Helm chart with the examples as input. Users can also provide value overrides.
	@ci_scripts/render-examples.sh $(VALUES) || exit 1

##@ Test
# Tasks related to testing the Helm chart

.PHONY: lint
lint: check-helm-version ## Lint the Helm chart with ct
	@echo "Linting Helm chart..."
	ct lint --config=ct.yaml || exit 1

.PHONY: pre-commit
pre-commit: render ## Test the Helm chart with pre-commit
	@echo "Checking the Helm chart with pre-commit..."
	pre-commit run --all-files || exit 1

.PHONY: unittest
unittest: check-helm-version ## Run unittests on the Helm chart
	@echo "Running unit tests on helm chart..."
	@if [ ! -d "unittests" ]; then \
		echo "Error: 'unittests' directory does not exist."; \
		exit 1; \
	fi
	@if ! ls unittests/*.yaml 1> /dev/null 2>&1; then \
		echo "Error: No test files found in 'unittests' directory."; \
		exit 1; \
	fi
	cd helm-charts/splunk-otel-collector && helm unittest --strict -f "../../unittests/*.yaml" . || exit 1

# Has to exceed the sum of a suite's own waits plus its cleanup, since go test counts
# cleanup against the same deadline: a suite that hits its inner timeouts should fail on
# its own assertion rather than panic here and skip teardown. The db2 suite is the
# longest: 15m Helm + 15m Db2 + 5m + 5m readiness + 5m metrics + 4m events, then up to
# 15m of teardown. The workflow sets no timeout-minutes, so the job's own ceiling is
# GitHub's 360m default.
TEST_TIMEOUT ?= 75m

# Example Usage:
#   make functionaltest
#   make functionaltest SKIP_SETUP=true SKIP_TEARDOWN=true SKIP_TESTS=true TEARDOWN_BEFORE_SETUP=true SUITE="functional" UPDATE_EXPECTED_RESULTS=true KUBE_TEST_ENV="kind" KUBECONFIG="/path/to/kubeconfig"
.PHONY: functionaltest
functionaltest: ## Run functional tests for this Helm chart with optional tags and environment variables
	@echo "Running functional tests for this helm chart..."
	cd functional_tests && go test -v -timeout $(TEST_TIMEOUT) ./$(SUITE)/... || exit 1

##@ Changelog
# Tasks related to changelog management

.PHONY: chlog-available
chlog-available: ## Validate the chloggen tool is available
	@if [ -z "$(CHLOGGEN)" ]; then \
		echo "Error: chloggen is not available. Please run 'make install-chloggen' or 'make install-tools' to install it."; \
		exit 1; \
	fi

# Example Usage:
# 	make chlog-new CHANGE_TYPE=enhancement COMPONENT=agent NOTE="Add X" ISSUES='[42]'
# 	make chlog-new [CHANGE_TYPE=enhancement] [COMPONENT=agent] [NOTE="Add X"] [ISSUES='[42]'] [FILENAME=add-x] [SUBTEXT="Add Y"]
.PHONY: chlog-new
chlog-new: chlog-available ## Creates or updates a YAML file under .chloggen
	ci_scripts/chloggen-new.sh || exit 1

.PHONY: chlog-validate
chlog-validate: chlog-available ## Validates changelog requirements for pull requests
	$(CHLOGGEN) validate || exit 1
	ci_scripts/chloggen-pr-validate.sh || exit 1

.PHONY: chlog-preview
chlog-preview: chlog-validate ## Provide a preview of the generated CHANGELOG.md file for a release
	$(CHLOGGEN) update --dry || exit 1

# Example Usage: make chlog-update
.PHONY: chlog-update
chlog-update: ## Creates an update to CHANGELOG.md for a release entry from content in .chloggen
	$(CHLOGGEN) update --version "[$(VERSION)] - $$(date +'%Y-%m-%d')" || exit 1; \
	ci_scripts/chloggen-update.sh || exit 1
	make chlog-validate || exit 1

# Example Usage:
#		make chlog-release-notes
#		make chlog-release-notes OUTPUT=file
.PHONY: chlog-release-notes
chlog-release-notes: ## Prints out the current release notes to stdout or RELEASE.md
	@ESCAPED_VER=$$(echo $(VERSION) | sed 's/\./\\./g'); \
	VER_PATTERN="\[$${ESCAPED_VER}\]"; \
	echo "Extracting release notes for version $(VERSION)"; \
	if [ "$(OUTPUT)" = "file" ]; then \
		awk "\$$0 ~ /$$VER_PATTERN/{flag=1; next} /^## \[/{flag=0} flag && NF" CHANGELOG.md > helm-charts/splunk-otel-collector/RELEASE.md; \
		echo "Release notes written to RELEASE.md"; \
	else \
		awk "\$$0 ~ /$$VER_PATTERN/{flag=1; next} /^## \[/{flag=0} flag && NF" CHANGELOG.md; \
	fi

##@ CI Scripts
# Tasks related to continuous integration

# Example Usage:
#   make update-docker-image FILE_PATH=./path/to/values.yaml QUERY_STRING='.images.splunk' FILTER='v1.0'
.PHONY: update-docker-image
update-docker-image: ## Updates the Docker image tag in a YAML file to the latest version
	@if [ -z "$(FILE_PATH)" ] || [ -z "$(QUERY_STRING)" ]; then \
		echo "Error: FILE_PATH and QUERY_STRING are mandatory."; \
		echo "Usage: make update-docker-image FILE_PATH=path/to/file.yaml QUERY_STRING='yq.query' FILTER='v1.0' [DEBUG=--debug]"; \
		exit 1; \
	fi
	ci_scripts/update-docker-image.sh "$(FILE_PATH)" "$(QUERY_STRING)" "$(FILTER)" $(DEBUG)

# Example Usage:
#   make update-chart-dep CHART_PATH=./helm-charts/splunk-otel-collector/Chart.yaml SUBCHART_NAME='opentelemetry-operator'
.PHONY: update-chart-dep
update-chart-dep: dep-update ## Updates the dependency version in the Chart.yaml file to the latest version
	@if [ -z "$(CHART_PATH)" ] || [ -z "$(SUBCHART_NAME)" ]; then \
		echo "Error: CHART_PATH and SUBCHART_NAME are mandatory."; \
		echo "Usage: make update-docker-image FILE_PATH=path/to/file.yaml QUERY_STRING='yq.query' [DEBUG=--debug]"; \
		exit 1; \
	fi
	ci_scripts/update-chart-dependency.sh $(CHART_PATH) $(SUBCHART_NAME) $(DEBUG_MODE)

# Usage Examples:
#   make prepare-release
#       - Prepares for a new release using the current chart and app version in Chart.yaml.
#         Automatically increments the chart version.
#         Commits and pushes changes to a new branch unless CREATE_BRANCH is set to "false".
#   make prepare-release CHART_VERSION=1.2.3 APP_VERSION=1.2.0 CREATE_BRANCH=false
#       - Prepares for a new release with the chart version explicitly set to 1.2.3 and the app version to 1.2.0.
#         Changes remain local if CREATE_BRANCH is set to "false", suitable for workflows that do not immediately push to remote.
.PHONY: prepare-release
prepare-release: ## Prepares for a new release of the helm chart. Optionally specify CHART_VERSION and APP_VERSION.
	ci_scripts/prepare-release.sh CREATE_BRANCH=${CREATE_BRANCH} CHART_VERSION=${CHART_VERSION} APP_VERSION=${APP_VERSION}

.PHONY: update-operator-crds
update-operator-crds: ## Update CRDs in the opentelemetry-operator-crds subchart
	ci_scripts/update-crds.sh

# Prometheus Operator CRD version used for functional tests (PodMonitor/ServiceMonitor).
PROMETHEUS_OPERATOR_CRD_VERSION ?= 0.90.0
PROMETHEUS_CRD_BASE_URL := https://raw.githubusercontent.com/prometheus-operator/prometheus-operator/v$(PROMETHEUS_OPERATOR_CRD_VERSION)/example/prometheus-operator-crd
PROMETHEUS_CRD_OUTPUT := functional_tests/functional/testdata/manifests/prometheus_operator_crds.yaml

.PHONY: update-prometheus-crds
update-prometheus-crds: ## Re-vendor Prometheus Operator CRDs (PodMonitor + ServiceMonitor) for functional tests
	@echo "Downloading Prometheus Operator CRDs v$(PROMETHEUS_OPERATOR_CRD_VERSION)..."
	@{ \
	echo "---"; \
	echo "# Prometheus Operator CRDs v$(PROMETHEUS_OPERATOR_CRD_VERSION)"; \
	echo "# Re-generate with: make update-prometheus-crds PROMETHEUS_OPERATOR_CRD_VERSION=<version>"; \
	curl -sfL "$(PROMETHEUS_CRD_BASE_URL)/monitoring.coreos.com_podmonitors.yaml" | tail -n +2; \
	curl -sfL "$(PROMETHEUS_CRD_BASE_URL)/monitoring.coreos.com_servicemonitors.yaml"; \
	} > $(PROMETHEUS_CRD_OUTPUT)
	@echo "Written to $(PROMETHEUS_CRD_OUTPUT) ($$(wc -l < $(PROMETHEUS_CRD_OUTPUT)) lines)"

# Define a delegation target for each module
.PHONY: $(ALL_MODS)
$(ALL_MODS):
	@echo "Running target '$(TARGET)' in module '$@' as part of group '$(GROUP)'"
	$(MAKE) --no-print-directory -C $@ $(TARGET)

# Trigger each module's delegation target
.PHONY: for-all-target
for-all-target: $(ALL_MODS)

.PHONY: tidy-all
tidy-all:
	@for dir in $$(find . -type f -name "go.mod" -exec dirname {} \; | sort | egrep '^./'); do \
		echo "Running go mod tidy in $$dir"; \
		(cd "$$dir" && go mod tidy) || exit 1; \
	done

.PHONY: gofmt-all
gofmt-all:
	@$(MAKE) for-all-target TARGET='gofmt'

.PHONY: govulncheck-all
govulncheck-all:
	@$(MAKE) for-all-target TARGET='govulncheck'

.PHONY: golint-all
golint-all:
	@$(MAKE) for-all-target TARGET='golint'

.PHONY: gogci-all
gogci-all:
	@$(MAKE) for-all-target TARGET='gogci'

.PHONY: gomoddownload
gomoddownload:
	@$(MAKE) for-all-target TARGET="moddownload"

.PHONY: update-matrix-versions
update-matrix-versions: ## Update matrix, ex: K8s cluster versions used for testing. Set DEBUG=-debug to enable debug logs.
	go run ./tools/k8s_versions/update_k8s_versions.go $(DEBUG)

.PHONY: kubeconform
kubeconform: ## Run kubeconform validation on all rendered manifests
	./ci_scripts/kubeconform-all.sh $(K8S_VERSION)

.PHONY: generate-crd-schemas
generate-crd-schemas: ## Generate JSON schemas from operator CRDs for kubeconform
	ci_scripts/generate-crd-schemas.sh

##@ Kind Cluster Management
# Tasks for managing Kind clusters for local functional testing

# Configuration for Kind cluster management
KUBECONFIG_TEST ?= /tmp/kube-config-splunk-otel-collector-chart-functional-testing
KIND_CLUSTER_NAME ?= kind
K8S_VERSION ?= v1.37.0

.PHONY: kind-setup
kind-setup: ## Create kind cluster for functional testing
	@echo "Creating kind cluster for functional testing..."
	@if kind get clusters | grep -q "^$(KIND_CLUSTER_NAME)$$"; then \
		echo "Kind cluster '$(KIND_CLUSTER_NAME)' already exists. Use 'make kind-delete' to remove it first."; \
		exit 1; \
	fi
	kind create cluster \
		--kubeconfig=$(KUBECONFIG_TEST) \
		--config=./.github/workflows/configs/kind-config.yaml \
		--image=kindest/node:$(K8S_VERSION) \
		--name=$(KIND_CLUSTER_NAME)
	@echo "Kind cluster '$(KIND_CLUSTER_NAME)' created successfully"
	@echo "Setting up cluster dependencies..."
	@echo "Approving kubelet TLS server certificates..."
	kubectl --kubeconfig=$(KUBECONFIG_TEST) get csr -o=jsonpath='{range.items[?(@.spec.signerName=="kubernetes.io/kubelet-serving")]}{.metadata.name}{" "}{end}' | xargs -r kubectl --kubeconfig=$(KUBECONFIG_TEST) certificate approve
	@echo "Setting kindnet resource limits..."
	KUBECONFIG=$(KUBECONFIG_TEST) ci_scripts/kind-set-kindnet-limits.sh
	@echo "Updating helm dependencies..."
	$(MAKE) dep-update
	@echo "=== Kind cluster setup complete ==="
	@echo "Cluster name: $(KIND_CLUSTER_NAME)"
	@echo "KUBECONFIG is set to: $(KUBECONFIG_TEST)"
	@echo "To use this cluster, run: export KUBECONFIG=$(KUBECONFIG_TEST)"

.PHONY: kind-delete
kind-delete: ## Delete kind cluster and remove kubeconfig
	@echo "Deleting kind cluster..."
	@if kind get clusters | grep -q "^$(KIND_CLUSTER_NAME)$$"; then \
		kind delete cluster --name=$(KIND_CLUSTER_NAME); \
		echo "Kind cluster '$(KIND_CLUSTER_NAME)' deleted successfully"; \
	else \
		echo "Kind cluster '$(KIND_CLUSTER_NAME)' does not exist"; \
	fi
	@if [ -f "$(KUBECONFIG_TEST)" ]; then \
		rm -f "$(KUBECONFIG_TEST)"; \
		echo "Removed kubeconfig file: $(KUBECONFIG_TEST)"; \
	fi
	@echo "=== Kind cluster cleanup complete ==="

TEST_IMAGE_PLATFORM ?= linux/amd64
PYTHON_TEST_IMAGE ?= python_test:latest
NODEJS_TEST_IMAGE ?= nodejs_test:latest
JAVA_TEST_IMAGE ?= java_test:latest
DOTNET_TEST_IMAGE ?= dotnet_test:latest

.PHONY: kind-build-test-images
kind-build-test-images: ## Build test app images and load them into kind cluster
	@echo "Building Python test app image..."
	docker build --platform=$(TEST_IMAGE_PLATFORM) -t $(PYTHON_TEST_IMAGE) functional_tests/functional/testdata/python
	@echo "Building Node.js test app image..."
	docker build --platform=$(TEST_IMAGE_PLATFORM) -t $(NODEJS_TEST_IMAGE) functional_tests/functional/testdata/nodejs
	@echo "Building Java test app image..."
	docker build --platform=$(TEST_IMAGE_PLATFORM) -t $(JAVA_TEST_IMAGE) functional_tests/functional/testdata/java
	@echo "Building .NET test app image..."
	docker build --platform=$(TEST_IMAGE_PLATFORM) -t $(DOTNET_TEST_IMAGE) functional_tests/functional/testdata/dotnet
	@echo "Loading test app images into kind cluster..."
	kind load docker-image $(PYTHON_TEST_IMAGE) --name=$(KIND_CLUSTER_NAME)
	kind load docker-image $(NODEJS_TEST_IMAGE) --name=$(KIND_CLUSTER_NAME)
	kind load docker-image $(JAVA_TEST_IMAGE) --name=$(KIND_CLUSTER_NAME)
	kind load docker-image $(DOTNET_TEST_IMAGE) --name=$(KIND_CLUSTER_NAME)
	@echo "=== Test images loaded into kind ==="

.PHONY: functionaltest-local
functionaltest-local: ## Run functional tests using local kind cluster (automatically sets up and tears down cluster)
	@echo "Running functional tests with automated kind cluster management..."
	@echo "=== Setting up kind cluster ==="
	$(MAKE) kind-setup
	@echo ""
	@echo "=== Building and loading test images ==="
	$(MAKE) kind-build-test-images
	@echo ""
	@echo "=== Running functional tests ==="
	@echo "Using kind cluster: $(KIND_CLUSTER_NAME)"
	@echo "Using kubeconfig: $(KUBECONFIG_TEST)"
	@echo "UPDATE_EXPECTED_RESULTS is enabled to update golden files"
	@-KUBECONFIG=$(KUBECONFIG_TEST) KUBE_TEST_ENV=kind K8S_VERSION=$(K8S_VERSION) $(MAKE) functionaltest SUITE=$(or $(SUITE),functional); \
	TEST_EXIT_CODE=$$?; \
	echo ""; \
	echo "=== Cleaning up kind cluster ==="; \
	$(MAKE) kind-delete; \
	echo ""; \
	if [ $$TEST_EXIT_CODE -eq 0 ]; then \
		echo "✅ Functional tests completed successfully"; \
	else \
		echo "❌ Functional tests failed (exit code: $$TEST_EXIT_CODE)"; \
	fi; \
	exit $$TEST_EXIT_CODE
