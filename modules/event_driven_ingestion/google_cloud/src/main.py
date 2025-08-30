import base64
import json
import logging
import os
from typing import Dict, List, Optional

import functions_framework
import requests
from google.cloud import logging as cloud_logging
from google.cloud import secretmanager

TROCCO_BASE_URL = "https://trocco.io"

cloud_logging_client = cloud_logging.Client()
cloud_logging_client.setup_logging()
logger = logging.getLogger(__name__)


def load_job_definition_mappings() -> List[Dict]:
    """Load job definition mappings from job_definition_mappings.json file."""
    try:
        job_definition_mappings_file = os.path.join(
            os.path.dirname(__file__), "job_definition_mappings.json"
        )
        with open(job_definition_mappings_file, "r", encoding="utf-8") as f:
            job_definition_mappings = json.load(f)
        logger.info(
            f"Loaded {len(job_definition_mappings)} job definition mappings from job_definition_mappings.json file"
        )
        return job_definition_mappings
    except FileNotFoundError:
        raise FileNotFoundError(
            "job_definition_mappings.json file not found. Please ensure it exists in the same directory as this script."
        )
    except json.JSONDecodeError as e:
        raise ValueError(
            f"Invalid JSON format in job_definition_mappings.json: {str(e)}"
        )
    except Exception as e:
        raise Exception(f"Error loading job_definition_mappings.json: {str(e)}")


def validate_environment():
    """Validate environment variables."""
    if not os.environ.get("PROJECT_ID"):
        raise ValueError("PROJECT_ID environment variable is not set")
    if not os.environ.get("TROCCO_API_KEY_SECRET_ID"):
        raise ValueError("TROCCO_API_KEY_SECRET_ID environment variable is not set")
    if not os.environ.get("SLACK_WEBHOOK_URL_SECRET_ID"):
        raise ValueError("SLACK_WEBHOOK_URL_SECRET_ID environment variable is not set")


def validate_cloud_event(cloud_event) -> Optional[Dict]:
    """Validate CloudEvent and return data."""
    if not hasattr(cloud_event, "data") or not cloud_event.data:
        raise ValueError("CloudEvent data is missing or empty")
    message_data = cloud_event.data["message"]["data"]
    decoded_data = base64.b64decode(message_data).decode("utf-8")
    data = json.loads(decoded_data)
    if "bucket" not in data or "name" not in data:
        raise ValueError(f"Required fields missing from CloudEvent data: {data}")
    if data["name"].startswith("dist/"):
        logger.info(
            f"Skipping CloudEvent for file: {data['name']} (Cloud Run Functions Deployment)"
        )
        return None
    return data


def get_trocco_api_key() -> str:
    """Get TROCCO API key from Secret Manager."""
    client = secretmanager.SecretManagerServiceClient()
    project_id = os.environ.get("PROJECT_ID")
    secret_id = os.environ.get("TROCCO_API_KEY_SECRET_ID")
    secret_name = f"projects/{project_id}/secrets/{secret_id}/versions/latest"
    response = client.access_secret_version(request={"name": secret_name})
    return response.payload.data.decode("UTF-8")


def find_job_definition_mapping(
    file_path: str, job_definition_mappings: List[Dict]
) -> Dict:
    """Find matching job definition mapping for file path."""
    for mapping in job_definition_mappings:
        if "path_prefix" in mapping and "job_definition_id" in mapping:
            if file_path.startswith(mapping["path_prefix"]):
                return mapping
    raise ValueError(f"No matching job definition mapping found for file: {file_path}")


def execute_trocco_job(
    job_definition_id: str,
    trocco_api_key: str,
    root_bucket: str,
    file_path: str,
    file_created_at: str,
    file_updated_at: str,
) -> Dict:
    """Execute TROCCO job via API."""
    url = f"https://trocco.io/api/jobs?job_definition_id={job_definition_id}"
    headers = {
        "Authorization": f"Token {trocco_api_key}",
        "Content-Type": "application/json",
    }
    data = {
        "custom_variables": [
            {"name": "$file_uri$", "value": f"gs://{root_bucket}/{file_path}"},
            {"name": "$path_prefix$", "value": file_path},
            {"name": "$file_created_at$", "value": file_created_at},
            {"name": "$file_updated_at$", "value": file_updated_at},
        ]
    }
    try:
        response = requests.post(url, headers=headers, json=data)
        if response.status_code != 200:
            raise ValueError(
                f"TROCCO API error: {response.status_code} - {response.text}"
            )
        return response.json()
    except requests.exceptions.RequestException as e:
        raise ValueError(f"TROCCO API request failed: {str(e)}")


def get_slack_webhook_url() -> str:
    """Get Slack webhook URL from Secret Manager."""
    client = secretmanager.SecretManagerServiceClient()
    project_id = os.environ.get("PROJECT_ID")
    secret_id = os.environ.get("SLACK_WEBHOOK_URL_SECRET_ID")
    secret_name = f"projects/{project_id}/secrets/{secret_id}/versions/latest"
    response = client.access_secret_version(request={"name": secret_name})
    return response.payload.data.decode("UTF-8")


def send_slack_notification(error_message: str):
    """Send error notification to Slack."""
    try:
        webhook_url = get_slack_webhook_url()
        payload = {"text": error_message}
        response = requests.post(webhook_url, json=payload)
        if response.status_code != 200:
            logger.error(
                f"Failed to send Slack notification: {response.status_code} - {response.text}"
            )
    except Exception as e:
        logger.error(f"Error sending Slack notification: {str(e)}")


@functions_framework.cloud_event
def handle_gcs_event(cloud_event):
    """Handle GCS file upload event."""
    try:
        validate_environment()
        job_definition_mappings = load_job_definition_mappings()
        if len(job_definition_mappings) == 0:
            raise ValueError(
                "job definition mappings configuration is empty or invalid"
            )
        data = validate_cloud_event(cloud_event)
        if data is None:
            return
        root_bucket = data["bucket"]
        file_path = data["name"]
        file_created_at = data["timeCreated"]
        file_updated_at = data["updated"]
        mapping = find_job_definition_mapping(file_path, job_definition_mappings)
        job_definition_id = str(mapping["job_definition_id"])
        trocco_api_key = get_trocco_api_key()
        logger.info(
            f"Executing TROCCO job_definition {job_definition_id} for file: gs://{root_bucket}/{file_path}"
        )
        result = execute_trocco_job(
            job_definition_id,
            trocco_api_key,
            root_bucket,
            file_path,
            file_created_at,
            file_updated_at,
        )

        logger.info(f"TROCCO job started successfully: {result}")
    except Exception as e:
        error_message = f"Error processing CloudEvent: {str(e)}"
        logger.error(error_message, exc_info=True)
        send_slack_notification(error_message)
        raise
