terraform {
  required_providers {
    minio = {
      source  = "aminueza/minio"
      version = ">= 3.48.0"
    }
  }
  required_version = ">= 1.8.0"
}
