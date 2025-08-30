# Event Driven Ingestion - AWS Module

S3にファイルがアップロードされた際に、自動的にTROCCO転送ジョブを実行するAWSモジュールです。

## アーキテクチャ

1. S3にファイルがアップロードされると、SQSキューにメッセージが送信
2. SQSイベントをトリガーにLambda関数が実行
3. Lambda関数がTROCCO APIを呼び出して転送ジョブを実行
4. エラー発生時はSlackに通知

## 使用方法

```hcl
module "event_driven_ingestion_aws" {
  source = "./modules/event_driven_ingestion/aws"

  module_config = {
    region      = "ap-northeast-1"
    bucket_name = "your-data-bucket"
    job_definition_mappings = [
      {
        path_prefix       = "data/sales/"
        job_definition_id = 123
      },
      {
        path_prefix       = "data/marketing/"
        job_definition_id = 456
      }
    ]
  }

  trocco_api_key      = var.trocco_api_key
  slack_webhook_url   = var.slack_webhook_url
}
```

## Variables

| Name                                    | Description                              | Type           | Required |
| --------------------------------------- | ---------------------------------------- | -------------- | -------- |
| `module_config`                         | イベントドリブン取り込みモジュールの設定 | `object`       | Yes      |
| `module_config.region`                  | AWSリージョン                            | `string`       | Yes      |
| `module_config.bucket_name`             | 監視対象のS3バケット名                   | `string`       | Yes      |
| `module_config.job_definition_mappings` | ファイルパスとTROCCO転送設定のマッピング | `list(object)` | Yes      |
| `trocco_api_key`                        | TROCCO API キー                          | `string`       | Yes      |
| `slack_webhook_url`                     | Slack Webhook URL（エラー通知用）        | `string`       | Yes      |

## job_definition_mappings

ファイルパスのプレフィックスとTROCCO転送設定IDのマッピングを設定します。

```hcl
job_definition_mappings = [
  {
    path_prefix       = "data/sales/"     # S3内のファイルパス
    job_definition_id = 123               # 対応するTROCCO転送設定ID
  }
]
```

## 作成されるリソース

- **SQS Queue**: S3イベント受信用
- **SQS Dead Letter Queue**: メッセージ処理失敗時用
- **Lambda Function**: TROCCO API呼び出し処理
- **IAM Role/Policy**: Lambda実行用の権限
- **Parameter Store**: API Key とWebhook URLの保存
- **CloudWatch Log Group**: Lambda実行ログ
- **S3 Event Notification**: S3 → SQS連携設定

## リソース間の関係

```mermaid
graph TB
    S3[S3 Bucket<br/>ファイルアップロード] --> SEN[S3 Event Notification]
    SEN --> SQS[SQS Queue<br/>イベントメッセージ]
    SQS --> L1
    SQS -.->|失敗時| DLQ[Dead Letter Queue]

    subgraph Lambda["Lambda Function"]
        L1[メッセージ処理<br/>・SQS受信<br/>・S3イベント解析<br/>・設定確認]
        L2[認証情報取得<br/>・Parameter Store<br/>・TROCCO API Key<br/>・S3ファイル情報]
        L3[API呼び出し<br/>・TROCCO転送ジョブ実行]
        LE[エラー通知<br/>・Slack Webhook URL取得<br/>・エラーメッセージ送信]

        L1 --> L2
        L2 --> L3
        L1 -.->|エラー時| LE
        L2 -.->|エラー時| LE
        L3 -.->|エラー時| LE
    end

    L3 --> TROCCO[TROCCO API<br/>転送ジョブ実行]
    LE -.-> Slack[Slack Webhook<br/>エラー通知]
    Lambda --> CW[CloudWatch Logs]

    IAM[IAM Role/Policy] -.->|権限付与| Lambda
```

## 注意事項

- Lambda関数は`python3.11`ランタイムを使用
- ファイルパスが`dist/`で始まる場合はスキップ（デプロイメントファイル除外）
- エラー発生時はSlackに通知後、例外を再発生

## 必要な権限

Lambda実行ロールには以下の権限が設定されます：

- S3オブジェクトの読み取り（`s3:GetObject`）
- Parameter Storeからの値取得（`ssm:GetParameter`）
- SQSメッセージの処理（`sqs:ReceiveMessage`, `sqs:DeleteMessage`）
- CloudWatch Logsへの書き込み
