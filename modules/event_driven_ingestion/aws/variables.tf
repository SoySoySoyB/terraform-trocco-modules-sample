variable "module_config" {
  description = "Configuration for the event-driven ingestion - aws module"
  type = object({
    region      = string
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
  type        = string
  sensitive   = true
}

locals {
  lambda_function_name             = "trocco-event-driven-ingestion-from-s3"
  lambda_source_dir                = "${path.module}/src"
  lambda_zip_path                  = "${path.module}/dist/src.zip"
  trocco_api_key_parameter_name    = "/trocco/api-key/${local.lambda_function_name}"
  slack_webhook_url_parameter_name = "/trocco/slack-webhook-url/${local.lambda_function_name}"
}
