variable "module_config" {
  description = "Configuration for the event driven ingestion - google cloud module"
  type = object({
    project = object({
      id     = string
      number = string
    })
    location    = string
    bucket_name = string
    job_definition_mappings = list(object({
      path_prefix       = string
      job_definition_id = number
    }))
  })
}

variable "trocco_api_key" {
  description = "API Key for TROCCO"
  type        = string
  sensitive   = true
}

variable "slack_webhook_url" {
  description = "Slack Webhook URL"
  type = string
  sensitive = true
}

locals {
  function_name       = "trocco-event-driven-ingestion"
  function_source_dir = "${path.module}/src"
  function_zip_path   = "${path.module}/dist/src.zip"
  default_service_account = {
    eventarc = {
      member = "serviceAccount:service-${var.module_config.project.number}@gcp-sa-eventarc.iam.gserviceaccount.com"
    }
  }
}
