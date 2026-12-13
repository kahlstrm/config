resource "google_project_iam_custom_role" "terraform_state_lister" {
  role_id     = "terraformStateLister"
  title       = "Terraform state lister"
  description = "List objects in the Terraform state bucket"
  permissions = ["storage.objects.list"]
}

# External Secrets reads the cluster secret through workload identity.
locals {
  external_secrets_principal = "principal://iam.googleapis.com/projects/638826885263/locations/global/workloadIdentityPools/klusse/subject/system:serviceaccount:external-secrets:gcp-secret-manager"
}

resource "google_secret_manager_secret_iam_member" "external_secrets_local_kubernetes" {
  secret_id = "projects/${local.project}/secrets/local-kubernetes"
  role      = "roles/secretmanager.secretAccessor"
  member    = local.external_secrets_principal
}

import {
  to = google_project_iam_custom_role.terraform_state_lister
  id = "projects/${local.project}/roles/terraformStateLister"
}

import {
  to = google_secret_manager_secret_iam_member.external_secrets_local_kubernetes
  id = "projects/${local.project}/secrets/local-kubernetes roles/secretmanager.secretAccessor ${local.external_secrets_principal}"
}
