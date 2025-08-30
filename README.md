# terraform-trocco-modules-sample

このリポジトリは、TROCCOに関連するTerraformモジュールのサンプル集です。AWSやGoogle Cloudなど、イベント駆動型のデータ連携・処理をTROCCOと連携して実現するための構成例を提供しています。

## 概要

本リポジトリは、TROCCOとクラウドサービスを連携したデータ連携の自動化をTerraformで実装する際の参考となるモジュールを提供します。

## 利用方法

1. 必要なクラウドプロバイダーのディレクトリ（例：`aws` や `google_cloud`）に移動します。
2. 各モジュールの `README.md` を参照し、Terraformの変数や利用手順を確認してください。
3. サンプルコードを自身の環境に合わせてカスタマイズし、Terraformでデプロイします。

## ディレクトリ構成

- modules/
    - event_driven_ingestion/
        - aws/
        - google_cloud/
