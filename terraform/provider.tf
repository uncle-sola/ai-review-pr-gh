terraform {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
  }

  # State is stored in Azure blob storage. The storage account, container and key
  # are passed in at init time by the workflow (-backend-config).
  backend "azurerm" {}
}

provider "azurerm" {
  features {}

  storage_use_azuread = true

  # No subscription_id here: it comes from ARM_SUBSCRIPTION_ID, which the workflows set from the
  # GitHub environment's AZURE_SUBSCRIPTION_ID variable and scripts/tf.sh sets from your az login.
  # The workflows sign in as ai-review-pr-gh-github with a federated credential (ARM_USE_OIDC).

  # Don't check or register resource providers: ai-review-pr-gh-github has no subscription-wide role
  # to do it with, and everything this uses is already registered
  resource_provider_registrations = "none"
}
