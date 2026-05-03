# azure-aks-hipaa-platform — operator Makefile
# All targets assume you have run `az login` and selected a subscription.

TF_DIR        ?= terraform
K8S_DIR       ?= k8s
ENVIRONMENT   ?= dev
TFVARS        ?= terraform.tfvars

.DEFAULT_GOAL := help

.PHONY: help
help: ## Show this help
	@awk 'BEGIN {FS = ":.*##"; printf "\nUsage: make \033[36m<target>\033[0m\n\n"} /^[a-zA-Z_-]+:.*?##/ { printf "  \033[36m%-20s\033[0m %s\n", $$1, $$2 }' $(MAKEFILE_LIST)

.PHONY: init
init: ## terraform init (with backend if backend.tf exists)
	cd $(TF_DIR) && terraform init -upgrade

.PHONY: fmt
fmt: ## terraform fmt -recursive
	cd $(TF_DIR) && terraform fmt -recursive

.PHONY: validate
validate: ## terraform validate
	cd $(TF_DIR) && terraform validate

.PHONY: plan
plan: ## terraform plan with tfvars
	cd $(TF_DIR) && terraform plan -var-file=$(TFVARS) -out=plan.out

.PHONY: apply
apply: ## terraform apply the saved plan
	cd $(TF_DIR) && terraform apply plan.out

.PHONY: destroy
destroy: ## terraform destroy — REQUIRES confirmation
	cd $(TF_DIR) && terraform destroy -var-file=$(TFVARS)

.PHONY: kubeconfig
kubeconfig: ## fetch AKS credentials into ~/.kube/config
	$(eval RG := $(shell cd $(TF_DIR) && terraform output -raw resource_group_name))
	$(eval AKS := $(shell cd $(TF_DIR) && terraform output -raw aks_cluster_name))
	az aks get-credentials --resource-group $(RG) --name $(AKS) --overwrite-existing
	kubelogin convert-kubeconfig -l azurecli || true

.PHONY: apply-k8s
apply-k8s: ## apply all k8s manifests in dependency order
	kubectl apply -f $(K8S_DIR)/sample-workload/namespace.yaml
	kubectl apply -f $(K8S_DIR)/addons/network-policies/
	kubectl apply -f $(K8S_DIR)/addons/csi-secrets-store/
	kubectl apply -f $(K8S_DIR)/addons/kured.yaml
	kubectl apply -f $(K8S_DIR)/sample-workload/

.PHONY: destroy-k8s
destroy-k8s: ## delete the sample workload + addons (keeps the namespace)
	-kubectl delete -f $(K8S_DIR)/sample-workload/ --ignore-not-found
	-kubectl delete -f $(K8S_DIR)/addons/csi-secrets-store/ --ignore-not-found
	-kubectl delete -f $(K8S_DIR)/addons/network-policies/ --ignore-not-found

.PHONY: lint
lint: ## terraform fmt check + tflint + tfsec + checkov + kubeconform
	cd $(TF_DIR) && terraform fmt -recursive -check
	cd $(TF_DIR) && tflint --recursive
	tfsec $(TF_DIR) --soft-fail
	checkov -d $(TF_DIR) --quiet --soft-fail
	find $(K8S_DIR) -name '*.yaml' | xargs kubeconform -strict -ignore-missing-schemas

.PHONY: docs
docs: ## generate terraform-docs for each module
	@for d in $(TF_DIR)/modules/*/; do \
	  echo "==> $$d"; \
	  terraform-docs markdown table --output-file README.md --output-mode inject $$d; \
	done

.PHONY: cost
cost: ## show an Infracost estimate of the current plan
	infracost breakdown --path $(TF_DIR) --terraform-var-file $(TFVARS)
