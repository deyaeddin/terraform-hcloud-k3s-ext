terraform {
  required_providers {
    helm = {
      source                = "hashicorp/helm"
      version               = ">= 3.0.0"
      configuration_aliases = [helm.default, helm.configured]
    }

    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = ">= 3.0.0"
    }
  }
  required_version = ">= 1.8.0"
}
