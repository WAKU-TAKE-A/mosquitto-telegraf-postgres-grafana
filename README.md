# Mosquitto・Telegraf・PostgreSQL・Grafana環境 作成手順書

既存コンテナと区別するため、ホスト側のポートを次のようにずらします。  
**コンテナ内部のポートは変更せず、ホスト側だけ変更**します。

## 1. ポート構成

| サービス | ホスト側 | コンテナ側 | 用途 |
|---|---:|---:|---|
| Mosquitto | `1884/tcp` | `1883/tcp` | MQTT |
| Telegraf | `8093/udp` | `8092/udp` | Influx Line Protocol受信 |
| Telegraf | `8126/udp` | `8125/udp` | StatsD受信 |
| Telegraf | `8095/tcp` | `8094/tcp` | Influx Line Protocol受信 |
| Grafana | `3001/tcp` | `3000/tcp` | Web画面 |
| PostgreSQL | `5433/tcp` | `5432/tcp` | データベース |

認証情報は原則として統一します。

```text
ユーザー名：user
パスワード：userpass
```

Telegraf自体にはログインユーザーはありません。Mosquitto、PostgreSQL、Grafanaに上記認証情報を設定します。

> `docker ps` のPORTS欄が単に `1883/tcp` のような表示で、  
> `0.0.0.0:1883->1883/tcp` となっていない場合、ホストには公開されていません。  
> その場合は本来ポート競合しませんが、今回は区別しやすいようにずらして公開します。

---

# 2. フォルダ構成

任意の場所に、次のフォルダを作成します。

```text
iot-stack/
├─ .gitignore
├─ compose.yml
├─ .env
├─ README.md
├─ mosquitto/
│  └─ config/
│     ├─ mosquitto.conf
│     └─ passwd
├─ telegraf/
│  └─ telegraf.conf
└─ grafana/
   └─ provisioning/
      ├─ dashboards/
      │  ├─ dashboards.yml
      │  └─ sample_telemetry.json
      └─ datasources/
         └─ postgres.yml
```

Linux/macOSの場合：

```bash
mkdir -p iot-stack/mosquitto/config
mkdir -p iot-stack/telegraf
mkdir -p iot-stack/grafana/provisioning/dashboards
mkdir -p iot-stack/grafana/provisioning/datasources
cd iot-stack
```

PowerShellの場合：

```powershell
New-Item -ItemType Directory -Force iot-stack/mosquitto/config
New-Item -ItemType Directory -Force iot-stack/telegraf
New-Item -ItemType Directory -Force iot-stack/grafana/provisioning/dashboards
New-Item -ItemType Directory -Force iot-stack/grafana/provisioning/datasources
Set-Location iot-stack
```

---

# 3. 環境変数ファイル

`iot-stack/.env`

```env
MQTT_USER=user
MQTT_PASSWORD=userpass

POSTGRES_DB=telemetry
POSTGRES_USER=user
POSTGRES_PASSWORD=userpass

GRAFANA_ADMIN_USER=user
GRAFANA_ADMIN_PASSWORD=userpass
```

---

# 4. Docker Composeファイル

`iot-stack/compose.yml`

```yaml
services:
  mosquitto:
    image: eclipse-mosquitto:2
    restart: unless-stopped
    ports:
      - "1884:1883"
    volumes:
      - ./mosquitto/config:/mosquitto/config:ro
      - mosquitto_data:/mosquitto/data
      - mosquitto_log:/mosquitto/log

  postgres:
    image: timescale/timescaledb:latest-pg16
    restart: unless-stopped
    environment:
      POSTGRES_DB: ${POSTGRES_DB}
      POSTGRES_USER: ${POSTGRES_USER}
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD}
    ports:
      - "5433:5432"
    volumes:
      - postgres_data:/var/lib/postgresql/data
    healthcheck:
      test:
        - CMD-SHELL
        - pg_isready -U "$${POSTGRES_USER}" -d "$${POSTGRES_DB}"
      interval: 5s
      timeout: 5s
      retries: 20

  telegraf:
    image: telegraf:latest
    restart: unless-stopped
    depends_on:
      mosquitto:
        condition: service_started
      postgres:
        condition: service_healthy
    environment:
      MQTT_USER: ${MQTT_USER}
      MQTT_PASSWORD: ${MQTT_PASSWORD}
      POSTGRES_DB: ${POSTGRES_DB}
      POSTGRES_USER: ${POSTGRES_USER}
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD}
    ports:
      - "8093:8092/udp"
      - "8126:8125/udp"
      - "8095:8094/tcp"
    volumes:
      - ./telegraf/telegraf.conf:/etc/telegraf/telegraf.conf:ro

  grafana:
    image: grafana/grafana:latest
    restart: unless-stopped
    depends_on:
      postgres:
        condition: service_healthy
    ports:
      - "3001:3000"
    environment:
      GF_SECURITY_ADMIN_USER: ${GRAFANA_ADMIN_USER}
      GF_SECURITY_ADMIN_PASSWORD: ${GRAFANA_ADMIN_PASSWORD}

      POSTGRES_DB: ${POSTGRES_DB}
      POSTGRES_USER: ${POSTGRES_USER}
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD}
    volumes:
      - grafana_data:/var/lib/grafana
      - ./grafana/provisioning:/etc/grafana/provisioning:ro

volumes:
  mosquitto_data:
  mosquitto_log:
  postgres_data:
  grafana_data:
```

同じDocker Composeプロジェクト内では、コンテナ間通信にホスト側の変更後ポートは使いません。

例えばTelegrafから接続するときは次のポートです。

```text
mosquitto:1883
postgres:5432
```

ホストPCや外部機器から接続するときだけ、変更後のポートを使います。

```text
ホスト名:1884   MQTT
ホスト名:5433   PostgreSQL
ホスト名:3001   Grafana
```

> **TimescaleDBについて**  
> 本構成では PostgreSQL 16 に TimescaleDB 拡張を組み込んだ `timescale/timescaledb:latest-pg16` を使用しています。通常の PostgreSQL テーブルもそのまま動作し、保持期間ポリシー（Retention Policy）を設定しない限りデータが自動削除されることはありません。  
> 既存の `postgres:16`（Debianベース）ボリュームからデータを引き継ぐ場合は、OS違いによる照合順序（collation）の警告を避けるため、事前に `pg_dump` でバックアップして新規ボリュームへリストアすることを推奨します。

---

# 5. Mosquitto設定

`iot-stack/mosquitto/config/mosquitto.conf`

```conf
listener 1883
allow_anonymous false

password_file /mosquitto/config/passwd

persistence true
persistence_location /mosquitto/data/

log_dest stdout
```

## パスワードファイルの作成

`iot-stack` フォルダで以下を実行します。

### Linux/macOS

```bash
docker run --rm \
  -v "$PWD/mosquitto/config:/mosquitto/config" \
  eclipse-mosquitto:2 \
  mosquitto_passwd -b -c /mosquitto/config/passwd user userpass
```

### Windows PowerShell

```powershell
docker run --rm -v "${PWD}/mosquitto/config:/mosquitto/config" eclipse-mosquitto:2 mosquitto_passwd -b -c /mosquitto/config/passwd user userpass
```

### Windowsコマンドプロンプト

```cmd
docker run --rm -v "%cd%\mosquitto\config:/mosquitto/config" eclipse-mosquitto:2 mosquitto_passwd -b -c /mosquitto/config/passwd user userpass
```

作成後、次のファイルが存在することを確認します。

```text
mosquitto/config/passwd
```

パスワードはハッシュ化されて記録されます。

---

# 6. Telegraf設定

`iot-stack/telegraf/telegraf.conf`

```toml
[agent]
  interval = "10s"
  flush_interval = "5s"
  omit_hostname = true

###############################################################################
# MQTT受信
###############################################################################

[[inputs.mqtt_consumer]]
  servers = ["tcp://mosquitto:1883"]
  topics = ["test01/#"]

  username = "${MQTT_USER}"
  password = "${MQTT_PASSWORD}"

  client_id = "telegraf-test01"
  qos = 0
  persistent_session = false

  topic_tag = "topic"
  name_override = "test01"

  data_format = "json"
  
  json_string_fields = ["TrigTime"]

###############################################################################
# UDP 8092受信
# ホスト側では8093/udp
# データ形式：Influx Line Protocol
###############################################################################

[[inputs.socket_listener]]
  service_address = "udp://:8092"
  data_format = "influx"

###############################################################################
# TCP 8094受信
# ホスト側では8095/tcp
# データ形式：Influx Line Protocol
###############################################################################

[[inputs.socket_listener]]
  service_address = "tcp://:8094"
  data_format = "influx"

###############################################################################
# StatsD
# ホスト側では8126/udp
###############################################################################

[[inputs.statsd]]
  service_address = ":8125"

###############################################################################
# PostgreSQL出力
###############################################################################

[[outputs.postgresql]]
  connection = "host=postgres port=5432 user=${POSTGRES_USER} password=${POSTGRES_PASSWORD} dbname=${POSTGRES_DB} sslmode=disable"
```

MQTTでは、次のようなJSONを想定しています。

```json
{
  "meter01": 101.2,
  "meter02": 0.45,
  "meter03": 12.3,
  "meter04": 55
}
```

送信先トピック例（`test01/#` 配下はすべて PostgreSQL の `test01` テーブルに格納されます）：

```text
test01/room1
```

MQTTだけを使用し、TelegrafのUDP/TCP入力を使用しない場合は、以下の設定を削除しても問題ありません。

- `ports` の `8093:8092/udp`
- `ports` の `8126:8125/udp`
- `ports` の `8095:8094/tcp`
- `inputs.socket_listener`
- `inputs.statsd`

---

# 7. Grafanaデータソース・ダッシュボード設定

`iot-stack/grafana/provisioning/datasources/postgres.yml`

```yaml
apiVersion: 1

datasources:
  - name: PostgreSQL
    uid: postgres
    type: postgres
    access: proxy

    url: postgres:5432
    user: $POSTGRES_USER
    isDefault: true

    secureJsonData:
      password: $POSTGRES_PASSWORD

    jsonData:
      database: $POSTGRES_DB
      sslmode: disable
      postgresVersion: 1600
      timescaledb: true
```

`iot-stack/grafana/provisioning/dashboards/dashboards.yml`

```yaml
apiVersion: 1

providers:
  - name: Sample Dashboards
    orgId: 1
    folder: ""
    type: file
    disableDeletion: false
    editable: true
    options:
      path: /etc/grafana/provisioning/dashboards
      foldersFromFilesStructure: false
```

Grafana起動時に、PostgreSQLデータソースと初期サンプルダッシュボード（`grafana/provisioning/dashboards/sample_telemetry.json`）が自動登録されます。

---

# 8. コンテナ起動

`compose.yml` がある `iot-stack` フォルダで実行します。

```bash
docker compose -p iot-stack up -d
```

`-p iot-stack` を指定することで、既存のCompose環境とプロジェクト名を分離します。

状態を確認します。

```bash
docker compose -p iot-stack ps
```

想定されるポート表示は次のとおりです。

```text
mosquitto   0.0.0.0:1884->1883/tcp
postgres    0.0.0.0:5433->5432/tcp
telegraf    0.0.0.0:8093->8092/udp
telegraf    0.0.0.0:8126->8125/udp
telegraf    0.0.0.0:8095->8094/tcp
grafana     0.0.0.0:3001->3000/tcp
```

---

# 9. ログ確認

全サービスのログ：

```bash
docker compose -p iot-stack logs --tail 100
```

Telegrafだけ確認：

```bash
docker compose -p iot-stack logs -f telegraf
```

Mosquittoだけ確認：

```bash
docker compose -p iot-stack logs -f mosquitto
```

PostgreSQLだけ確認：

```bash
docker compose -p iot-stack logs -f postgres
```

Grafanaだけ確認：

```bash
docker compose -p iot-stack logs -f grafana
```

リアルタイム表示は `Ctrl+C` で終了できます。コンテナは停止しません。

---

# 10. MQTT送信テスト

## コンテナ内部から送信

```bash
docker compose -p iot-stack exec mosquitto mosquitto_pub \
  -h localhost \
  -p 1883 \
  -u user \
  -P userpass \
  -t test01/room1 \
  -m '{"meter01":101.2,"meter02":0.45}'
```

PowerShellでは1行で実行できます。

```powershell
docker compose -p iot-stack exec mosquitto mosquitto_pub -h localhost -p 1883 -u user -P userpass -t test01/room1 -m '{"meter01":101.2,"meter02":0.45}'
```

ここではコンテナ内部から接続するため、ポートは `1883` です。

## ホストPCから送信

ホストに `mosquitto_pub` がインストールされている場合：

```bash
mosquitto_pub \
  -h localhost \
  -p 1884 \
  -u user \
  -P userpass \
  -t test01/room1 \
  -m '{"meter01":101.2,"meter02":0.45}'
```

ホストPCからは変更後のポート `1884` を使います。

---

# 11. PostgreSQL確認

テーブル一覧：

```bash
docker compose -p iot-stack exec postgres psql -U user -d telemetry -c "\dt"
```

MQTTデータ確認：

```bash
docker compose -p iot-stack exec postgres psql -U user -d telemetry -c "SELECT * FROM test01 ORDER BY time DESC LIMIT 10;"
```

現在の主な列（`public.test01`）：

```text
time
topic
humidity
temperature
"TrigTime"
meter
meter01
meter02
meter03
meter04
```

MQTT送信後、Telegrafのフラッシュ処理まで数秒待ってから確認してください。

ホスト側のPostgreSQLクライアントから接続する場合：

```text
ホスト：localhost
ポート：5433
データベース：telemetry
ユーザー：user
パスワード：userpass
```

`psql` の例：

```bash
psql -h localhost -p 5433 -U user -d telemetry
```

---

# 12. Grafana確認

ブラウザから次を開きます。

```text
http://localhost:3001
```

ログイン情報：

```text
ユーザー名：user
パスワード：userpass
```

Grafanaのデータソース画面に、次のデータソースが登録されていることを確認します。

```text
PostgreSQL
```

また、初期サンプルダッシュボードとして **`Sample Telemetry Dashboard`**（`sample-telemetry`）が自動登録されています。MQTT送信テスト後に開くと、`public.test01` の `meter01`〜`meter04` の最新値と時系列トレンドをそのまま確認できます。

GrafanaパネルのSQL例：

```sql
SELECT
  time AS "time",
  meter01
FROM public.test01
WHERE $__timeFilter(time)
ORDER BY time ASC;
```

複数列を同時に表示する場合：

```sql
SELECT
  time AS "time",
  meter01,
  meter02
FROM public.test01
WHERE $__timeFilter(time)
ORDER BY time ASC;
```

---

# 13. 外部機器からの接続情報

外部PC・計測器からDockerホストへ接続する場合（`<ホストIP>` は実際のホストIPに読み替えてください）：

## MQTT

```text
ブローカー：<ホストIP>
ポート：1884
ユーザー：user
パスワード：userpass
```

## Grafana

```text
http://<ホストIP>:3001
```

## PostgreSQL

```text
ホスト：<ホストIP>
ポート：5433
データベース：telemetry
ユーザー：user
パスワード：userpass
```

外部PCから接続できない場合は、Dockerを実行しているPCのファイアウォールで対象ポートを許可する必要があります。

---

# 14. 停止・再起動・削除

停止：

```bash
docker compose -p iot-stack stop
```

再開：

```bash
docker compose -p iot-stack start
```

再起動：

```bash
docker compose -p iot-stack restart
```

コンテナを削除して終了：

```bash
docker compose -p iot-stack down
```

データを残したままコンテナだけ削除するため、再度起動すればPostgreSQLやGrafanaのデータは復元されます。

データも含めて完全削除する場合：

```bash
docker compose -p iot-stack down -v
```

> `down -v` を実行すると、PostgreSQLの蓄積データとGrafanaの設定も削除されます。

---

# 15. セキュリティ・運用上の注意

`user / userpass` は動作確認には使用できますが、外部ネットワークやインターネットに公開する環境には適していません。実運用・常設環境では以下の対策を行ってください。

## 15.1 公開ポートの最小化

特に次のポートをインターネットへ直接公開しないでください。

```text
1884  MQTT
5433  PostgreSQL
8093  Telegraf UDP
8126  StatsD UDP
8095  Telegraf TCP
```

* **ローカル限定にする**：ローカルPCからしか接続しない場合、`127.0.0.1` にバインドします。

```yaml
ports:
  - "127.0.0.1:5433:5432"
```

```yaml
ports:
  - "127.0.0.1:3001:3000"
```

* **不要なポート公開を削除する**：外部から PostgreSQL へ直接接続しない場合や、Telegraf の UDP/TCP/StatsD 受信を使わない場合は、`compose.yml` の該当 `ports:` 自体を削除してください（コンテナ間通信は Docker 内部ネットワークで行われるため動作に影響しません）。

## 15.2 コンテナログの最小化（ログローテーション）

長期稼働でコンテナの標準出力ログが蓄積してディスクを圧迫しないよう、`compose.yml` の各サービスに `logging` 設定を追加してサイズと世代数を制限することを推奨します。

```yaml
    logging:
      driver: "json-file"
      options:
        max-size: "10m"
        max-file: "3"
```

## 15.3 TLS 化（通信暗号化）

本構成は初期状態で平文通信（HTTP / MQTT / `sslmode=disable`）となっています。外部ネットワークや複数拠点から接続する場合は TLS 化してください。

* **Grafana（HTTPS 化）**：Grafana の前段に Nginx や Caddy などのリバースプロキシを配置して TLS（HTTPS）終端を行い、`grafana` コンテナ自体の `3001` ポート公開は `127.0.0.1:3001:3000` に限定するか、`ports:` を削除して同一 Docker ネットワーク経由のみで接続します。
* **Mosquitto（MQTTS 化）**：`mosquitto/config/mosquitto.conf` でポート `8883` に証明書を設定します（`compose.yml` 側でも `8883:8883` を公開し、Telegraf 側の `servers` も必要に応じて更新します）。

```conf
listener 8883
cafile /mosquitto/config/certs/ca.crt
certfile /mosquitto/config/certs/server.crt
keyfile /mosquitto/config/certs/server.key
allow_anonymous false
password_file /mosquitto/config/passwd
```

* **PostgreSQL**：原則として外部公開せず（`ports:` を削除または `127.0.0.1` 限定）、同一 Docker ネットワーク内からのみ接続する構成を推奨します。外部クライアントから直接接続する必要がある場合は、PostgreSQL 側で SSL を有効化し、接続文字列を `sslmode=require`（または `verify-full`）に変更してください。

この構成では、既存環境を停止せずに、別プロジェクト・別ホストポート・別ボリュームで新しい環境を並行稼働できます。