/*
- SQS Queues
*/

resource "aws_sqs_queue" "event_driven_ingestion" {
  name                       = local.lambda_function_name
  visibility_timeout_seconds = 60 * 5
  message_retention_seconds  = 60 * 60 * 24 * 7
  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dead_letter.arn
    maxReceiveCount     = 3
  })
  tags = {
    Environment = "prod"
    TerraformManaged = true
  }
}

resource "aws_sqs_queue" "dead_letter" {
  name = "${local.lambda_function_name}-dlq"
  tags = {
    Environment = "prod"
    TerraformManaged = true
  }
}

resource "aws_sqs_queue_policy" "event_driven_ingestion" {
  queue_url = aws_sqs_queue.event_driven_ingestion.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Service = "s3.amazonaws.com"
        }
        Action   = "sqs:SendMessage"
        Resource = aws_sqs_queue.event_driven_ingestion.arn
        Condition = {
          ArnEquals = {
            "aws:SourceArn" = "arn:aws:s3:::${var.module_config.bucket_name}"
          }
        }
      }
    ]
  })
}


/*
- S3 Event Notification
*/

data "aws_s3_bucket" "event_driven_ingestion" {
  bucket = var.module_config.bucket_name
}

resource "aws_s3_bucket_notification" "event_driven_ingestion" {
  bucket = data.aws_s3_bucket.event_driven_ingestion.id
  queue {
    queue_arn = aws_sqs_queue.event_driven_ingestion.arn
    events = [
      "s3:ObjectCreated:*"
    ]
  }
  depends_on = [
    aws_sqs_queue_policy.event_driven_ingestion
  ]
}


/*
- IAM Role and Policies for Lambda Function
*/

resource "aws_iam_role" "event_driven_ingestion" {
  name = "TROCCOEventDrivenIngestionRole"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "lambda.amazonaws.com"
        }
      }
    ]
  })
  tags = {
    Environment = "prod"
    TerraformManaged = true
  }
}

resource "aws_iam_policy" "event_driven_ingestion" {
  name = "TROCCOEventDrivenIngestion"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "s3:GetObject"
        ]
        Resource = "arn:aws:s3:::${var.module_config.bucket_name}/*"
      },
      {
        Effect = "Allow"
        Action = [
          "ssm:GetParameter"
        ]
        Resource = [
          "arn:aws:ssm:${var.module_config.region}:*:parameter${local.trocco_api_key_parameter_name}",
          "arn:aws:ssm:${var.module_config.region}:*:parameter${local.slack_webhook_url_parameter_name}"
        ]
      },
      {
        Effect = "Allow"
        Action = [
          "sqs:ReceiveMessage",
          "sqs:DeleteMessage",
          "sqs:GetQueueAttributes"
        ]
        Resource = aws_sqs_queue.event_driven_ingestion.arn
      },
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents"
        ]
        Resource = "arn:aws:logs:${var.module_config.region}:*:*"
      },
    ]
  })
  tags = {
    Environment = "prod"
    TerraformManaged = true
  }
}

resource "aws_iam_role_policy_attachment" "event_driven_ingestion" {
  role       = aws_iam_role.event_driven_ingestion.name
  policy_arn = aws_iam_policy.event_driven_ingestion.arn
}


/*
- Lambda Function
*/

resource "aws_lambda_function" "event_driven_ingestion" {
  function_name    = local.lambda_function_name
  role             = aws_iam_role.event_driven_ingestion.arn
  filename         = data.archive_file.lambda.output_path
  source_code_hash = data.archive_file.lambda.output_base64sha256
  handler          = "main.handle_s3_event"
  runtime          = "python3.11"
  memory_size      = 256
  timeout          = 60
  environment {
    variables = {
      REGION                           = var.module_config.region
      TROCCO_API_KEY_PARAMETER_NAME    = local.trocco_api_key_parameter_name
      SLACK_WEBHOOK_URL_PARAMETER_NAME = local.slack_webhook_url_parameter_name
    }
  }
  tags = {
    Environment = "prod"
    TerraformManaged = true
  }
  depends_on = [
    aws_cloudwatch_log_group.event_driven_ingestion,
    aws_iam_role_policy_attachment.event_driven_ingestion,
  ]
}

resource "local_file" "job_definition_mappings" {
  content  = jsonencode(var.module_config.job_definition_mappings)
  filename = "${local.lambda_source_dir}/job_definition_mappings.json"
}

resource "null_resource" "install_dependencies" {
  triggers = {
    requirements_hash = filemd5("${local.lambda_source_dir}/requirements.txt")
    source_code_hash  = filemd5("${local.lambda_source_dir}/main.py")
  }

  provisioner "local-exec" {
    command = "cd ${local.lambda_source_dir} && pip install -r requirements.txt -t packages/"
  }
}

data "archive_file" "lambda" {
  type        = "zip"
  source_dir  = local.lambda_source_dir
  output_path = local.lambda_zip_path
  excludes = [
    "requirements.txt"
  ]
  depends_on = [
    local_file.job_definition_mappings,
    null_resource.install_dependencies,
  ]
}

resource "aws_lambda_event_source_mapping" "event_driven_ingestion" {
  event_source_arn = aws_sqs_queue.event_driven_ingestion.arn
  function_name    = aws_lambda_function.event_driven_ingestion.arn
  batch_size       = 1
  tags = {
    Environment = "prod"
    TerraformManaged = true
  }
}


/*
- Parameter Store for TROCCO API Key
*/

resource "aws_ssm_parameter" "trocco_api_key" {
  name  = local.trocco_api_key_parameter_name
  type  = "SecureString"
  value = var.trocco_api_key
  tags = {
    Environment = "prod"
    TerraformManaged = true
  }
}

resource "aws_ssm_parameter" "slack_webhook_url" {
  name  = local.slack_webhook_url_parameter_name
  type  = "SecureString"
  value = var.slack_webhook_url
  tags = {
    Environment = "prod"
    TerraformManaged = true
  }
}


/*
- CloudWatch Log Group
*/

resource "aws_cloudwatch_log_group" "event_driven_ingestion" {
  name              = "/aws/lambda/${local.lambda_function_name}"
  retention_in_days = 14
}
