# The state lives in the bucket this layer manages. The bucket already exists, so
# there is no creation cycle; prevent_destroy keeps Terraform from deleting it, and
# project owners can repair its IAM with gcloud.
terraform {
  backend "gcs" {
    bucket = "terraform-state-1751317459"
    prefix = "gcp-project"
  }
}
