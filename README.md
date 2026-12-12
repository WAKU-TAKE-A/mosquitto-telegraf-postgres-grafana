# Mosquitto・Telegraf・PostgreSQL・Grafana環境

MQTTで受けた計測データをTelegraf経由でTimescaleDBへ保存し、Grafanaで表示するDocker Compose構成です。

```text
device01 --MQTT QoS 1--> Mosquitto --subscribe--> Telegraf
                                                    |
                                                    v
Grafana <---SELECT--- TimescaleDB <---INSERT--- Telegraf
```

設定の正本は各設定ファイルです。このREADMEには設定ファイル全文を重複させず、手順と運用上の判断だけを書きます。

## 構成と既定の公開範囲

| サービス | ホスト側 | 既定バインド | 用途 |
|---|---:|---|---|
| Mosquitto | `1884/tcp` | `127.0.0.1` | MQTT |
| Grafana | `3001/tcp` | `127.0.0.1` | Web画面 |
| PostgreSQL | `5433/tcp` | `127.0.0.1` | 管理用接続 |
| Telegraf | `8093/udp` | `127.0.0.1` | Influx Line Protocol |
| Telegraf | `8126/udp` | `127.0.0.1` | StatsD |
| Telegraf | `8095/tcp` | `127.0.0.1` | Influx Line Protocol |

Telegrafのsocket/StatsD入力には認証がありません。既定ではループバック限定です。外部機器からMQTTを受ける場合も、まずホストのLANアドレスを指定してください。

```env
MQTT_BIND_ADDRESS=192.168.1.10
```

`0.0.0.0` は、ファイアウォールで接続元を制限できる場合だけ使ってください。PostgreSQLとTelegraf入力は、通常は外部公開しません。

コンテナ間通信はホスト側ポートを使わず、`mosquitto:1883`、`postgres:5432` のようにサービス名で接続します。

## 初期設定

必要なものはDocker EngineとDocker Compose v2です。

```bash
cp .env.example .env
```

`.env` の `CHANGE_ME...` を、すべて異なる強いパスワードに置き換えてください。`.env` と `mosquitto/config/passwd` はGit管理対象外です。

MQTTアカウントは保守しやすさのため固定名にしています。

| アカウント | 権限 |
|---|---|
| `device01` | `<table>/#` へpublishのみ |
| `telegraf` | `<table>/#` をsubscribeのみ |

機器を増やす場合は、`mosquitto/config/acl` に機器ごとのユーザーとトピックを追加し、パスワードファイルにも同じユーザーを追加してください。全機器で1アカウントを共有しないでください。既定の `device01` は任意の `<table>/#` へpublishできるため、認証済み機器が新しいテーブルを作れます。本番では機器ごとに `topic write test01/#` のように担当系統へ絞ってください。

パスワードファイルを作成します。

```bash
sh scripts/create-mosquitto-passwd.sh
```

起動します。

```bash
docker compose up -d
docker compose ps
```

Grafanaは既定では `http://127.0.0.1:3001` です。ログインには `.env` の `GRAFANA_ADMIN_USER` / `GRAFANA_ADMIN_PASSWORD` を使います。PostgreSQLデータソースとサンプルダッシュボードはprovisioningで登録されます。

## 動作確認

```bash
sh scripts/smoke-test.sh
```

このスクリプトは `test01/smoke` へQoS 1で1件publishし、Telegrafのflush後にPostgreSQLの行とGrafanaのhealth APIを確認します。

手動でpublishする場合は、publisher側もQoS 1にしてください。Telegraf側だけQoS 1でも、publisherからブローカーまでの欠落は防げません。

```bash
docker compose exec mosquitto mosquitto_pub \
  -h 127.0.0.1 -p 1883 \
  -u device01 -P '<MQTT_DEVICE_PASSWORD>' \
  -q 1 -t test01/room1 \
  -m '{"meter01":101.2,"meter02":0.45,"meter03":12.3,"meter04":55}'
```

トピックの先頭要素がテーブル名になります。たとえば `test01/room1` は `public.test01`、`test02/room1` は `public.test02` に保存され、完全なトピックは `topic` 列に残ります。先頭要素は英字または `_` で始まる英数字と `_` のみ、最大63文字です。

想定JSONは数値フィールドを持つオブジェクトです。新しいJSON項目が来ると、Telegrafが対象テーブルへ列を追加します。`meter01`〜`meter04`、`humidity`、`temperature`、`meter` は、整数表記で送られてもTelegrafでfloatへ変換します。

`trigger_time` は現時点では文字列として保存します。DBの `time` はTelegrafの受信時刻です。機器時刻を正とする場合は、機器側の時刻形式とタイムゾーンを決めたうえで、TelegrafのJSON timestamp解析を追加してください。

DB確認:

```bash
docker compose exec postgres psql \
  -U postgres_admin -d telemetry \
  -c "SELECT time, topic, meter01, meter02, meter03, meter04 FROM public.test01 ORDER BY time DESC LIMIT 10;"
```

`POSTGRES_USER` / `POSTGRES_DB` を変えた場合は読み替えてください。

## データベース権限

PostgreSQLの初期ユーザーは管理専用です。アプリケーションは次の最小権限ロールを使います。

| ロール | 用途 | 権限 |
|---|---|---|
| `telegraf_writer` | Telegraf | `public` スキーマへのテーブル作成と書き込み |
| `grafana_reader` | Grafana | テーブルのSELECTのみ |

新規ボリュームでは `postgres/init/01-roles.sh` が初回起動時にロールを作成します。既存ボリュームでは初期化スクリプトが再実行されないため、次を実行してください。

```bash
sh scripts/apply-db-roles.sh
```

このスクリプトは冪等で、`telegraf_writer` / `grafana_reader` のパスワードを `.env` の値へ更新する用途にも使えます。

## TimescaleDB

Telegrafが新規テーブルを作るときに、次を自動設定します。

- `time` を主軸とするhypertable、chunk間隔1日
- 7日経過したchunkへの圧縮ポリシー

保持期間ポリシーは、データを自動削除する判断になるため既定では設定しません。保持期間を決めたら、バックアップを確認したうえで明示的に設定してください。例:

```sql
SELECT add_retention_policy('public.test01', INTERVAL '365 days');
```

旧版で作られた通常テーブルをhypertable化する場合は、バックアップ後に次を実行します。データ量が多いと時間がかかります。

```sql
SELECT create_hypertable(
  'public.test01', 'time',
  chunk_time_interval => INTERVAL '1 day',
  migrate_data => TRUE,
  if_not_exists => TRUE
);
```

## パスワード変更

`.env` を書き換えて再起動するだけでは、既存データのパスワードは変わりません。

- MQTT: `.env` を更新し、`sh scripts/create-mosquitto-passwd.sh` を再実行してMosquittoを再起動
- `telegraf_writer` / `grafana_reader`: `.env` を更新し、`sh scripts/apply-db-roles.sh` を実行してTelegraf/Grafanaを再起動
- PostgreSQL管理者: `ALTER ROLE` で変更してから `.env` も更新
- Grafana管理者: Grafana画面、または `grafana cli admin reset-admin-password` で変更してから `.env` も更新

旧版のサンプル認証情報はGit履歴に残っています。実環境で使っていた場合は、履歴から消すより先に全パスワードを変更してください。

## バックアップと復旧

DBバックアップ:

```bash
sh scripts/backup.sh
```

`backups/` にPostgreSQL custom形式のdumpを作成します。このフォルダはGit管理対象外です。別媒体へのコピーと、定期実行は運用側で設定してください。

復旧は、対象DBを空にしたうえで `pg_restore` を使います。既存DBへ上書きする前に、必ず現在の状態もバックアップしてください。

```bash
docker compose exec -T postgres pg_restore \
  -U postgres_admin -d telemetry --clean --if-exists \
  < backups/telemetry-YYYYMMDD-HHMMSS.dump
```

GrafanaのダッシュボードとデータソースはGit内のprovisioningが正本です。Grafana画面で作ったユーザーや設定まで戻す必要がある場合は、`grafana_data` ボリュームも別途バックアップしてください。

## 更新

イメージは再現性のためバージョン固定しています。更新時は次を守ってください。

1. `sh scripts/backup.sh` でDBをバックアップする
2. `compose.yml` の対象イメージを1つだけ更新する
3. `docker compose pull`、`docker compose up -d`、`sh scripts/smoke-test.sh` を実行する
4. 問題があればタグを戻す。ただしDBやGrafanaのマイグレーション後は、単純なタグ戻しで復旧できない場合があるため、バックアップから戻す

TimescaleDBのイメージ更新だけでは、既存DB内の拡張バージョンは自動更新されません。リリースノートを確認し、必要な場合は `ALTER EXTENSION timescaledb UPDATE;` を計画して実行してください。

## 停止と削除

```bash
docker compose stop     # 停止
docker compose start    # 再開
docker compose down     # コンテナ削除、データは保持
docker compose down -v  # データも削除
```

`down -v` はPostgreSQL、Grafana、Mosquitto、Telegrafバッファのボリュームを削除します。

## セキュリティ上の未実装項目

この構成は、ループバックまたは信頼できるLAN内での利用を前提にしています。次は環境ごとに証明書やドメインが必要なため、リポジトリには組み込んでいません。

- MQTT over TLS（8883）
- Grafana HTTPS化とSecure Cookie
- PostgreSQL TLS

インターネットへ公開する場合は、ポートを直接開けず、TLS終端、ファイアウォール、接続元制限を先に設計してください。

## 静的チェック

```bash
sh scripts/check.sh
```

Git追跡対象の秘密ファイル、`latest` タグ、JSON/TOML構文、シェルスクリプト構文、Compose展開を検査します。
