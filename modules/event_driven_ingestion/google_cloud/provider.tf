terraform {
  required_version = "1.12.2"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "5.45.2"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "2.7.1"
    }
    local = {
      source  = "hashicorp/local"
      version = "2.5.3"
    }
  }
}

provider "google" {
  project                                       = var.module_config.project.id
  region                                        = var.module_config.location
  terraform_attribution_label_addition_strategy = "PROACTIVE"
  default_labels = {
    terraform_source = "terraform_trocco_modules__event_driven_ingestion"
  }
}
