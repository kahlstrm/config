terraform {
  required_version = ">= 1.10"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 8.0"
    }
    netbird = {
      source  = "netbirdio/netbird"
      version = ">= 0.0.11"
    }
  }
}

provider "google" {
  project = "infra-464520"
  region  = "europe-north1"
}

provider "netbird" {
  management_url = var.management_url
  token          = jsondecode(ephemeral.google_secret_manager_secret_version.netbird.secret_data)["pat"]
}

variable "management_url" {
  description = "Private NetBird Management API URL over wg-outer (override with http://localhost:8080 over SSH for break-glass)"
  type        = string
  default     = "https://netbird-admin.kalski.xyz"
}
