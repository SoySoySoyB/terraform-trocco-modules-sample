/*
- Enable APIs
*/

resource "google_project_service" "apis" {
  for_each = toset([
    "pubsub.googleapis.com",
    "eventarc.googleapis.com",
    "cloudbuild.googleapis.com",
    "run.googleapis.com",
    "cloudfunctions.googleapis.com",
  ])
  project            = var.module_config.project.id
  service            = each.value
  disable_on_destroy = false
}


/*
- Create Service Account
*/

resource "google_service_account" "event_driven_ingestion" {
  project      = var.module_config.project.id
  account_id   = local.function_name
  display_name = "Service Account for TROCCO Event Driven Ingestion"
}

resource "google_project_iam_member" "event_driven_ingestion" {
  for_each = toset([
    "roles/run.invoker",
    "roles/logging.logWriter",
  ])
  project = var.module_config.project.id
  role    = each.key
  member  = google_service_account.event_driven_ingestion.member
}


/*
- Publish Pub/Sub Messages from GCS
*/

resource "google_pubsub_topic" "event_driven_ingestion" {
  project = var.module_config.project.id
  name    = local.function_name
}

data "google_storage_project_service_account" "default" {
  project = var.module_config.project.id
}

resource "google_project_iam_member" "service_account__gcs_default" {
  project = var.module_config.project.id
  role    = "roles/pubsub.publisher"
  member  = data.google_storage_project_service_account.default.member
}

resource "google_storage_notification" "event_driven_ingestion" {
  bucket         = var.module_config.bucket_name
  topic          = google_pubsub_topic.event_driven_ingestion.id
  payload_format = "JSON_API_V1"
  event_types = [
    "OBJECT_FINALIZE",
  ]
}


/*
- Deploy Cloud Run Functions
*/

resource "google_project_iam_member" "service_account__eventarc_default" {
  project = var.module_config.project.id
  role    = "roles/eventarc.serviceAgent"
  member  = local.default_service_account.eventarc.member
}

resource "google_storage_bucket_iam_member" "service_account__eventarc_default" {
  bucket = var.module_config.bucket_name
  role   = "roles/storage.bucketViewer"
  member = local.default_service_account.eventarc.member
}


/*
- Create and Execute Cloud Run Functions
*/

resource "google_storage_bucket_iam_member" "event_driven_ingestion" {
  bucket = var.module_config.bucket_name
  role   = "roles/storage.objectViewer"
  member = google_service_account.event_driven_ingestion.member
}

resource "google_cloudfunctions2_function" "event_driven_ingestion" {
  project     = var.module_config.project.id
  name        = local.function_name
  description = "Trigger TROCCO Jobs on File Uploads to GCS"
  location    = var.module_config.location
  build_config {
    runtime     = "python311"
    entry_point = "handle_gcs_event"
    source {
      storage_source {
        bucket = var.module_config.bucket_name
        object = google_storage_bucket_object.event_driven_ingestion.name
      }
    }
  }
  service_config {
    available_memory               = "256M"
    timeout_seconds                = 60
    min_instance_count             = 1
    service_account_email          = google_service_account.event_driven_ingestion.email
    ingress_settings               = "ALLOW_INTERNAL_ONLY"
    all_traffic_on_latest_revision = true
    environment_variables = {
      PROJECT_ID                  = var.module_config.project.id
      TROCCO_API_KEY_SECRET_ID    = google_secret_manager_secret.trocco_api_key.secret_id
      SLACK_WEBHOOK_URL_SECRET_ID = google_secret_manager_secret.slack_webhook_url.secret_id
    }
  }
  event_trigger {
    pubsub_topic          = google_pubsub_topic.event_driven_ingestion.id
    event_type            = "google.cloud.pubsub.topic.v1.messagePublished"
    retry_policy          = "RETRY_POLICY_DO_NOT_RETRY"
    service_account_email = google_service_account.event_driven_ingestion.email
  }
  depends_on = [
    google_project_service.apis,
    google_storage_bucket_object.event_driven_ingestion,
    google_secret_manager_secret_iam_member.trocco_api_key__secret_accessor,
    google_secret_manager_secret_iam_member.slack_webhook_url__secret_accessor
  ]
}

resource "local_file" "job_definition_mappings" {
  content  = jsonencode(var.module_config.job_definition_mappings)
  filename = "${local.function_source_dir}/job_definition_mappings.json"
}

data "archive_file" "event_driven_ingestion" {
  type        = "zip"
  source_dir  = local.function_source_dir
  output_path = local.function_zip_path
  depends_on = [
    local_file.job_definition_mappings,
  ]
}

resource "google_storage_bucket_object" "event_driven_ingestion" {
  name   = "dist/${local.function_name}-${data.archive_file.event_driven_ingestion.output_md5}.zip"
  bucket = var.module_config.bucket_name
  source = data.archive_file.event_driven_ingestion.output_path
}

resource "google_secret_manager_secret" "trocco_api_key" {
  project   = var.module_config.project.id
  secret_id = "trocco-api-key-${local.function_name}"
  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "trocco_api_key" {
  secret      = google_secret_manager_secret.trocco_api_key.id
  secret_data = var.trocco_api_key
}

resource "google_secret_manager_secret_iam_member" "trocco_api_key__secret_accessor" {
  project   = var.module_config.project.id
  secret_id = google_secret_manager_secret.trocco_api_key.id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.event_driven_ingestion.member
}

resource "google_secret_manager_secret" "slack_webhook_url" {
  project   = var.module_config.project.id
  secret_id = "slack-webhook-url-${local.function_name}"
  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "slack_webhook_url" {
  secret      = google_secret_manager_secret.slack_webhook_url.id
  secret_data = var.slack_webhook_url
}

resource "google_secret_manager_secret_iam_member" "slack_webhook_url__secret_accessor" {
  project   = var.module_config.project.id
  secret_id = google_secret_manager_secret.slack_webhook_url.id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.event_driven_ingestion.member
}
