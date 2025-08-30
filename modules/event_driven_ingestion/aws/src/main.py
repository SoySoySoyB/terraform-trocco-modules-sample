import json
import logging
import os
import sys
from typing import Dict, List, Optional

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "packages"))

import boto3
import requests

TROCCO_BASE_URL = "https://trocco.io"

logger = logging.getLogger()
logger.setLevel(logging.INFO)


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
    if not os.environ.get("REGION"):
        raise ValueError("REGION environment variable is not set")
    if not os.environ.get("TROCCO_API_KEY_PARAMETER_NAME"):
        raise ValueError("TROCCO_API_KEY_PARAMETER_NAME environment variable is not set")
    if not os.environ.get("SLACK_WEBHOOK_URL_PARAMETER_NAME"):
        raise ValueError("SLACK_WEBHOOK_URL_PARAMETER_NAME environment variable is not set")


def validate_sqs_event(event) -> Optional[Dict]:
    """Validate SQS event and extract S3 event data."""
    if "Records" not in event or not event["Records"]:
        raise ValueError("SQS event records are missing or empty")

    sqs_record = event["Records"][0]
    if "body" not in sqs_record:
        raise ValueError("SQS record body is missing")

    try:
        s3_event = json.loads(sqs_record["body"])
    except json.JSONDecodeError as e:
        raise ValueError(f"Invalid JSON format in SQS message body: {str(e)}")

    if "Records" not in s3_event or not s3_event["Records"]:
        raise ValueError("S3 event records are missing or empty")

    s3_record = s3_event["Records"][0]
    if "s3" not in s3_record:
        raise ValueError("S3 data is missing from event record")

    s3_data = s3_record["s3"]
    if "bucket" not in s3_data or "object" not in s3_data:
        raise ValueError(f"Required fields missing from S3 event data: {s3_data}")

    bucket_name = s3_data["bucket"]["name"]
    object_key = s3_data["object"]["key"]

    if object_key.startswith("dist/"):
        logger.info(f"Skipping S3 event for file: {object_key} (Lambda deployment)")
        return None

    return {
        "bucket": bucket_name,
        "name": object_key,
    }


def get_trocco_api_key() -> str:
    """Get TROCCO API key from Parameter Store."""
    ssm_client = boto3.client("ssm", region_name=os.environ.get("REGION"))
    parameter_name = os.environ.get("TROCCO_API_KEY_PARAMETER_NAME")

    try:
        response = ssm_client.get_parameter(Name=parameter_name, WithDecryption=True)
        return response["Parameter"]["Value"]
    except Exception as e:
        raise ValueError(
            f"Failed to retrieve TROCCO API key from Parameter Store: {str(e)}"
        )


def get_s3_object_last_modified(bucket_name: str, object_key: str) -> str:
    """Get S3 object LastModified timestamp."""
    s3_client = boto3.client("s3", region_name=os.environ.get("REGION"))

    try:
        response = s3_client.head_object(Bucket=bucket_name, Key=object_key)
        return response["LastModified"].strftime("%Y-%m-%dT%H:%M:%S.%fZ")
    except Exception as e:
        raise Exception(
            f"Failed to get S3 object metadata for {bucket_name}/{object_key}: {str(e)}"
        )


def get_slack_webhook_url() -> str:
    """Get Slack webhook URL from Parameter Store."""
    ssm_client = boto3.client("ssm", region_name=os.environ.get("REGION"))
    parameter_name = os.environ.get("SLACK_WEBHOOK_URL_PARAMETER_NAME")

    try:
        response = ssm_client.get_parameter(Name=parameter_name, WithDecryption=True)
        return response["Parameter"]["Value"]
    except Exception as e:
        raise ValueError(
            f"Failed to retrieve Slack webhook URL from Parameter Store: {str(e)}"
        )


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
        # Slack通知エラーは元の処理をブロックしない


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
    file_last_modified_at: str,
) -> Dict:
    """Execute TROCCO job via API."""
    url = f"https://trocco.io/api/jobs?job_definition_id={job_definition_id}"
    headers = {
        "Authorization": f"Token {trocco_api_key}",
        "Content-Type": "application/json",
    }

    data = {
        "custom_variables": [
            {"name": "$file_uri$", "value": f"s3://{root_bucket}/{file_path}"},
            {"name": "$path_prefix$", "value": file_path},
            {"name": "$file_last_modified_at$", "value": file_last_modified_at},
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


def handle_s3_event(event, context):
    """Handle S3 file upload event via SQS."""
    try:
        validate_environment()

        job_definition_mappings = load_job_definition_mappings()
        if len(job_definition_mappings) == 0:
            raise ValueError(
                "job definition mappings configuration is empty or invalid"
            )

        data = validate_sqs_event(event)
        if data is None:
            return

        root_bucket = data["bucket"]
        file_path = data["name"]

        file_last_modified_at = get_s3_object_last_modified(root_bucket, file_path)

        mapping = find_job_definition_mapping(file_path, job_definition_mappings)
        job_definition_id = str(mapping["job_definition_id"])

        trocco_api_key = get_trocco_api_key()
        logger.info(
            f"Executing TROCCO job_definition {job_definition_id} for file: s3://{root_bucket}/{file_path}"
        )
        result = execute_trocco_job(
            job_definition_id,
            trocco_api_key,
            root_bucket,
            file_path,
            file_last_modified_at,
        )

        logger.info(f"TROCCO job started successfully: {result}")

    except Exception as e:
        error_message = f"Error processing SQS event: {str(e)}"
        logger.error(error_message, exc_info=True)
        send_slack_notification(error_message)
        raise
