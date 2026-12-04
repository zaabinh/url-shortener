# Deploy URL Shortener và Finance Manager trên cùng Vultr server

Ngày đối chiếu source: 03/12/2026. Tài liệu hướng dẫn thao tác, không xác nhận server đã được deploy. Chỉ thêm tài liệu; các cấu hình dưới đây cần được tạo trên server hoặc áp dụng vào workflow của từng repository.

## 1. Cấu hình thống nhất

| Thành phần | URL Shortener | Finance Manager Android — staging |
|---|---|---|
| Repository | `zaabinh/url-shortener` | `zaabinh/finance-manager-android` |
| Nhánh deploy | `master` | `develop` |
| Thư mục server | `/home/deploy/url-shortener` | `/home/deploy/finance-manager-android` |
| Compose project | `url-shortener-seminar` — giữ tên hiện tại | `finance-manager-staging` |
| File triển khai | `compose.yaml` + `compose.server.yaml` | `compose.server.yaml` độc lập |
| File môi trường | `.env` | `.env.staging` |
| Host port nội bộ | `127.0.0.1:8080` | `127.0.0.1:18080` |
| Domain | `urlshortener.zaabinh.id.vn` | `api-staging-dongfinance.zaabinh.id.vn` |
| Health | `/app/health` | `/actuator/health/readiness` |
| Backend | FastAPI | Spring Boot, profile `staging` |
| Database/Redis | Container và volume riêng | Container và volume riêng |

Server: **139.180.156.175**, Ubuntu **24.04 LTS x64**, user **deploy**. Một Nginx trên Ubuntu nhận cổng 80/443 và phân luồng theo hostname. Không cho hai project cùng chiếm host port 8080; các container vẫn có thể dùng cổng 8080 ở bên trong network riêng.

Finance là Android native: server chạy **backend API**, không chạy APK như website. Admin web chưa nằm trong phạm vi hướng dẫn. Domain Finance staging lấy từ `android/app/build.gradle.kts` trong checkout hiện tại; domain prod `api-dongfinance.zaabinh.id.vn` chưa được triển khai ở đây.

```mermaid
flowchart LR
    B[Browser / Android] --> C[Cloudflare HTTPS]
    C --> N[Nginx Ubuntu :443]
    N -->|urlshortener.zaabinh.id.vn| U[127.0.0.1:8080 — Shortener frontend]
    U --> UB[FastAPI]
    UB --> UD[(Shortener PostgreSQL / Redis)]
    N -->|api-staging-dongfinance.zaabinh.id.vn| F[127.0.0.1:18080 — Finance API]
    F --> FD[(Finance PostgreSQL / Redis)]
```

Hai stack dùng chung CPU/RAM/ổ đĩa và tài khoản deploy; đây là tách tài nguyên Docker theo project, không phải ranh giới bảo mật giữa hai bên không tin cậy. Chỉ cài Nginx/Docker một lần, không cài Caddy song song để tránh tranh cổng 80/443. Build lần lượt để giảm tải server.

## 2. Trước khi bắt đầu: đúng máy, đúng quyền

- **Máy cá nhân / PowerShell**: giữ private SSH key, sửa code, commit/push.
- **Vultr / Bash / deploy**: clone, tạo env, build và vận hành container.
- **Vultr Console / root**: bootstrap tài khoản hoặc khôi phục SSH khi cần.
- Nếu hệ thống vẫn báo file `/etc/sudo.conf` hoặc `/usr/bin/sudo` thuộc UID 1001: dừng. Hướng dẫn này giả định Ubuntu đã được cài lại sạch, không tiếp tục trên filesystem bị đổi owner hàng loạt.
- Không dùng `sudo git clone`, không chạy lệnh đổi owner đệ quy ở `/`, `/etc`, `/usr` hoặc `/var`. Clone bằng `deploy` để repo có đúng owner ngay từ đầu.
- Không chạy `docker compose down -v`, `docker volume prune` hoặc reinstall server trong quy trình cập nhật thông thường.

### 2.1. Đăng nhập bằng key hiện có

Trên **máy cá nhân**, tại thư mục chứa `vultr-actions`:

```powershell
ssh -o IdentitiesOnly=yes -i ./vultr-actions deploy@139.180.156.175
```

Nếu báo `REMOTE HOST IDENTIFICATION HAS CHANGED` sau reinstall, trước hết lấy fingerprint từ **Vultr Console**:

```bash
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
```

Đối chiếu fingerprint với thông báo trên máy cá nhân. Chỉ khi khớp, trên máy cá nhân chạy:

```powershell
ssh-keygen -R 139.180.156.175
ssh -o IdentitiesOnly=yes -i ./vultr-actions deploy@139.180.156.175
```

Kiểm tra fingerprint rồi chấp nhận key mới. Không tắt `StrictHostKeyChecking` để bỏ qua bước xác minh.

### 2.2. Nếu chưa có user deploy — chỉ làm trên Ubuntu mới

Trong **Vultr Console đang là root**:

```bash
adduser deploy
usermod -aG sudo deploy
install -d -m 700 -o deploy -g deploy /home/deploy/.ssh
nano /home/deploy/.ssh/authorized_keys
```

Dán nội dung **public key** `vultr-actions.pub` từ máy cá nhân, mỗi key một dòng. Không dán private key. Sau đó:

```bash
chown deploy:deploy /home/deploy/.ssh/authorized_keys
chmod 600 /home/deploy/.ssh/authorized_keys
```

Giữ Console mở, thử SSH ở terminal khác. Trong phiên **deploy**:

```bash
whoami
sudo whoami
```

Kỳ vọng lần lượt `deploy` và `root`; nhập mật khẩu đã đặt bằng `adduser` khi sudo hỏi. Nếu user đã có và hai kiểm tra đạt thì bỏ qua bootstrap, không tạo lại tài khoản.

## 3. Cài Docker và Nginx một lần trên server

Chạy bằng **deploy trên Vultr**, Ubuntu 24.04 amd64 mới, chưa có Docker từ nguồn khác:

```bash
sudo apt update
sudo apt install -y ca-certificates curl git nginx openssl util-linux
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
sudo tee /etc/apt/sources.list.d/docker.sources > /dev/null <<'EOF'
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: noble
Components: stable
Architectures: amd64
Signed-By: /etc/apt/keyrings/docker.asc
EOF
sudo apt update
sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo systemctl enable --now docker
sudo usermod -aG docker deploy
```

Thoát SSH rồi đăng nhập lại để group mới có hiệu lực:

```bash
exit
```

Sau khi SSH lại bằng deploy:

```bash
docker info
docker compose version
```

Group `docker` cấp quyền tương đương root trên host. Không mở Docker socket TCP ra Internet. Dùng Compose **2.24.4 trở lên** vì cấu hình dùng tag `!override` để thay port mapping, thay vì vô tình giữ cả port cũ và mới.

Nguồn: [Docker Engine trên Ubuntu](https://docs.docker.com/engine/install/ubuntu/), [quy tắc merge Compose](https://docs.docker.com/reference/compose-file/merge/).

## 4. Clone hai repository

Trên Vultr, bằng deploy:

```bash
cd /home/deploy
git clone --branch master https://github.com/zaabinh/url-shortener.git /home/deploy/url-shortener
git clone --branch develop https://github.com/zaabinh/finance-manager-android.git /home/deploy/finance-manager-android
```

Nếu thư mục đã có, kiểm tra `git status`/remote rồi dùng checkout hiện có; không clone chồng hoặc xóa thư mục. Với repo private, cấu hình quyền đọc GitHub trên server bằng deploy key riêng hoặc credential phù hợp. Key GitHub Actions → Vultr không tự cấp quyền Vultr → GitHub; không bật SSH agent forwarding.

Trước deploy lần đầu, chọn commit đã qua CI ở từng repo, ghi SHA bằng `git rev-parse HEAD`. Nếu tip nhánh chưa qua CI, checkout đúng SHA đã được kiểm tra thay vì mặc định tip đã an toàn. Bản vá Copy của Shortener cần được commit/push trước khi server clone/pull mới nhận được.

## 5. URL Shortener: chạy tại 127.0.0.1:8080

```bash
cd /home/deploy/url-shortener
pwd
openssl rand -hex 24
nano .env
```

Nếu `.env` đã có, sửa file đó, không ghi đè mật khẩu của database đã khởi tạo. Lấy chuỗi hex vừa sinh để điền:

```dotenv
POSTGRES_USER=shortener_user
POSTGRES_PASSWORD=THAY_BANG_CHUOI_HEX_RIENG_CHO_SHORTENER
POSTGRES_DB=url_shortener
SEMINAR_HTTP_PORT=8080
```

```bash
chmod 600 .env
nano compose.server.yaml
```

Nội dung **override** `compose.server.yaml`:

```yaml
services:
  postgres:
    restart: unless-stopped
  redis:
    restart: unless-stopped
  backend:
    restart: unless-stopped
    environment:
      BASE_URL: https://urlshortener.zaabinh.id.vn
      CORS_ORIGINS: https://urlshortener.zaabinh.id.vn
      OWNER_COOKIE_SECURE: "true"
  frontend:
    restart: unless-stopped
    ports: !override
      - "127.0.0.1:8080:8080"
```

```bash
echo '/compose.server.yaml' >> .git/info/exclude
docker compose -f compose.yaml -f compose.server.yaml config --quiet
docker compose -f compose.yaml -f compose.server.yaml up -d --build --wait --wait-timeout 300
docker compose -f compose.yaml -f compose.server.yaml ps
curl --fail http://127.0.0.1:8080/app/health
```

Health trả `{"status":"healthy"}`. Frontend Docker hiện không copy `.env*` vào build context; API URL mặc định rỗng nên request dùng cùng origin và short link dùng domain đang mở. Không hardcode `localhost` vào bundle frontend. Không cần thêm public domain riêng cho FastAPI.

Tài liệu dùng `-f` tường minh. Nếu trước đây có `compose.override.yaml`, file đó không được tự nạp trong các lệnh `-f` này; kiểm tra và chuyển các giá trị cần giữ sang `compose.server.yaml`. Giữ tên project `url-shortener-seminar` để không tạo volume mới ngoài ý muốn cho stack đã có dữ liệu.

## 6. Finance Manager: staging API tại 127.0.0.1:18080

### 6.1. Secrets và email bắt buộc

Source hiện tại yêu cầu **JWT key pair cố định**, **RESEND_API_KEY**, **MAIL_FROM** khi dùng profile staging. Chỉ database/Redis healthy chưa đủ để backend chạy. Cần API key Resend hợp lệ và địa chỉ gửi thuộc domain đã xác minh trong tài khoản Resend để kiểm thử OTP/email thật; không điền key giả để coi staging đã hoàn tất.

JWT key dưới đây hoàn toàn khác SSH key và TLS certificate. Sinh một lần, giữ qua các lần deploy; đổi key có thể làm token đã phát hành mất hiệu lực.

Trên Vultr bằng deploy:

```bash
install -d -m 700 /home/deploy/.config/finance-manager
```

Chỉ chạy hai lệnh sinh key nếu **chưa có key**, không ghi đè key đang dùng:

```bash
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out /home/deploy/.config/finance-manager/jwt-private.pem
openssl pkey -in /home/deploy/.config/finance-manager/jwt-private.pem -pubout -out /home/deploy/.config/finance-manager/jwt-public.pem
```

Backend Dockerfile hiện chạy UID/GID **10001:10001**. Cấp quyền đọc cho đúng group container, không mở private key cho mọi user:

```bash
sudo chgrp 10001 /home/deploy/.config/finance-manager /home/deploy/.config/finance-manager/jwt-private.pem /home/deploy/.config/finance-manager/jwt-public.pem
chmod 750 /home/deploy/.config/finance-manager
chmod 640 /home/deploy/.config/finance-manager/jwt-private.pem /home/deploy/.config/finance-manager/jwt-public.pem
```

Đây là thay group trên ba đường dẫn cụ thể; owner vẫn là deploy. Nếu Dockerfile đổi UID/GID, cập nhật group tương ứng. Thư mục sẽ được bind mount read-only vào backend, không đưa key vào image/Git.

### 6.2. File môi trường

```bash
cd /home/deploy/finance-manager-android
openssl rand -hex 24
nano .env.staging
```

```dotenv
POSTGRES_DB=finance_manager_staging
POSTGRES_USER=finance_staging
POSTGRES_PASSWORD=THAY_BANG_CHUOI_HEX_KHAC_SHORTENER
CORS_ALLOWED_ORIGINS=
RESEND_API_KEY=DIEN_KEY_RESEND_THAT
MAIL_FROM="FinTrack <DIA_CHI_GUI_DA_XAC_MINH>"
```

```bash
chmod 600 .env.staging
```

Android native không cần CORS. Khi có admin web thật, điền đúng HTTPS origin vào `CORS_ALLOWED_ORIGINS`; không dùng wildcard. File `.env.staging` để Compose đọc và inject env, Spring staging không tự đọc backend `.env` development.

### 6.3. Compose độc lập cho staging

Tạo **`compose.server.yaml` trên server**. Không merge file này với `docker-compose.yml` development, vì file development còn publish DB/Redis, dùng profile dev và host port 8080.

```bash
nano compose.server.yaml
```

```yaml
name: finance-manager-staging
services:
  postgres:
    image: postgres:17-alpine
    restart: unless-stopped
    environment:
      POSTGRES_DB: ${POSTGRES_DB:?Set POSTGRES_DB}
      POSTGRES_USER: ${POSTGRES_USER:?Set POSTGRES_USER}
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD:?Set POSTGRES_PASSWORD}
    volumes:
      - postgres_data:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U \"$$POSTGRES_USER\" -d \"$$POSTGRES_DB\""]
      interval: 5s
      timeout: 5s
      retries: 20
  redis:
    image: redis:7.4-alpine
    restart: unless-stopped
    command: ["redis-server", "--appendonly", "yes", "--maxmemory", "128mb", "--maxmemory-policy", "noeviction"]
    volumes:
      - redis_data:/data
    healthcheck:
      test: ["CMD", "redis-cli", "ping"]
      interval: 5s
      timeout: 3s
      retries: 20
  backend:
    image: finance-manager-backend:${FINANCE_IMAGE_TAG:-staging}
    build:
      context: ./backend
      dockerfile: Dockerfile
    restart: unless-stopped
    environment:
      SPRING_PROFILES_ACTIVE: staging
      SERVER_PORT: "8080"
      DB_HOST: postgres
      DB_PORT: "5432"
      DB_NAME: ${POSTGRES_DB:?Set POSTGRES_DB}
      DB_USERNAME: ${POSTGRES_USER:?Set POSTGRES_USER}
      DB_PASSWORD: ${POSTGRES_PASSWORD:?Set POSTGRES_PASSWORD}
      REDIS_HOST: redis
      REDIS_PORT: "6379"
      AUTH_RATE_LIMIT_KEY_PREFIX: "fintrack:staging:auth:rate-limit:"
      AUTH_JWT_ISSUER: fintrack-staging-api
      AUTH_JWT_PRIVATE_KEY: file:/run/finance-jwt/jwt-private.pem
      AUTH_JWT_PUBLIC_KEY: file:/run/finance-jwt/jwt-public.pem
      CORS_ALLOWED_ORIGINS: ${CORS_ALLOWED_ORIGINS:-}
      RESEND_API_KEY: ${RESEND_API_KEY:?Set real RESEND_API_KEY}
      MAIL_FROM: ${MAIL_FROM:?Set verified MAIL_FROM}
      MAIL_LOGO_URL: https://api-staging-dongfinance.zaabinh.id.vn/email/logo.png
      NOTIFICATION_PRODUCERS_ENABLED: "false"
      NOTIFICATION_EMAIL_ENABLED: "false"
    volumes:
      - /home/deploy/.config/finance-manager:/run/finance-jwt:ro
    ports:
      - "127.0.0.1:18080:8080"
    depends_on:
      postgres:
        condition: service_healthy
      redis:
        condition: service_healthy
volumes:
  postgres_data:
  redis_data:
```

Không dùng `container_name`, không publish Postgres/Redis. Redis rate limiting vẫn hoạt động; hai cờ notification chỉ tắt job/email notification tài chính, **không bỏ yêu cầu email authentication**. Bật notification sau theo tài liệu `docs/deployment/NOTIFICATIONS.md` của Finance.

```bash
echo '/compose.server.yaml' >> .git/info/exclude
export FINANCE_IMAGE_TAG="$(git rev-parse HEAD)"
docker compose --env-file .env.staging -f compose.server.yaml config --quiet
docker compose --env-file .env.staging -f compose.server.yaml up -d --build --wait --wait-timeout 300
docker compose --env-file .env.staging -f compose.server.yaml logs --tail=80 backend
curl --fail --retry 30 --retry-delay 3 --retry-connrefused --retry-max-time 180 --max-time 5 http://127.0.0.1:18080/actuator/health/readiness
```

Backend chưa khai báo Docker healthcheck trong mẫu này; `--wait` không thay thế kiểm tra HTTP readiness sau startup. Readiness phải trả `"status":"UP"`; kiểm tra log profile staging, Flyway thành công. Health 200 chưa chứng minh OTP/email thật hoạt động.

Flyway chạy migration khi startup; không sửa migration đã áp dụng, không dùng clean/repair hoặc xóa volume để che lỗi. Hướng dẫn staging cũ trong repo Finance thiếu Redis/JWT/email so với source hiện tại; dùng cấu hình đầy đủ ở đây cho lần triển khai này.

## 7. Cloudflare DNS và HTTPS cho cả hai hostname

### 7.1. Hai DNS record, một IP

Trong zone `zaabinh.id.vn`, tạo/sửa:

| Type | Name | Content | Proxy |
|---|---|---|---|
| A | `urlshortener` | `139.180.156.175` | Proxied |
| A | `api-staging-dongfinance` | `139.180.156.175` | Proxied |

TTL Auto. Nếu có record cũ/AAAA cho cùng hostname, kiểm tra để tránh trỏ sang origin khác. Zone phải đang active với nameserver Cloudflare. Đường dẫn API không cần DNS record riêng.

### 7.2. Origin certificate dùng chung hai hostname

Cloudflare → SSL/TLS → Origin Server → Create Certificate. Tạo PEM chứa cả hai SAN hostname chính xác:

```text
urlshortener.zaabinh.id.vn
api-staging-dongfinance.zaabinh.id.vn
```

Trên Vultr:

```bash
sudo install -d -m 700 /etc/nginx/ssl
sudo nano /etc/nginx/ssl/zaabinh-apps.pem
sudo nano /etc/nginx/ssl/zaabinh-apps.key
sudo chmod 600 /etc/nginx/ssl/zaabinh-apps.key
```

File `.pem` chứa Origin Certificate; `.key` chứa Private Key, gồm BEGIN/END. Không dán SSH key hoặc JWT key vào hai file này. Nếu đã có chứng chỉ chỉ chứa Shortener, cần chứng chỉ bao phủ Finance hoặc certificate riêng cho Finance, không dùng sai hostname.

Origin CA dùng cho Cloudflare → origin; giữ DNS proxy bật. Theo dõi ngày hết hạn. [Cloudflare Origin CA](https://developers.cloudflare.com/ssl/origin-configuration/origin-ca/)

### 7.3. Nginx duy nhất trên host

```bash
sudo nano /etc/nginx/sites-available/zaabinh-apps
```

```nginx
server {
    listen 80;
    server_name urlshortener.zaabinh.id.vn api-staging-dongfinance.zaabinh.id.vn;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl;
    server_name urlshortener.zaabinh.id.vn;
    ssl_certificate /etc/nginx/ssl/zaabinh-apps.pem;
    ssl_certificate_key /etc/nginx/ssl/zaabinh-apps.key;
    ssl_protocols TLSv1.2 TLSv1.3;

    location / {
        proxy_pass http://127.0.0.1:8080;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}

server {
    listen 443 ssl;
    server_name api-staging-dongfinance.zaabinh.id.vn;
    ssl_certificate /etc/nginx/ssl/zaabinh-apps.pem;
    ssl_certificate_key /etc/nginx/ssl/zaabinh-apps.key;
    ssl_protocols TLSv1.2 TLSv1.3;

    location / {
        proxy_pass http://127.0.0.1:18080;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```

Nếu trước đây đã enable `/etc/nginx/sites-enabled/urlshortener` theo hướng dẫn cũ, bỏ riêng symlink đó sau khi kiểm tra `ls -l /etc/nginx/sites-enabled`; giữ file source để đối chiếu. Không để hai file enabled khai báo trùng hostname. Không xóa cấu hình site khác.

```bash
sudo ln -sfn /etc/nginx/sites-available/zaabinh-apps /etc/nginx/sites-enabled/zaabinh-apps
sudo nginx -t
```

Chỉ khi kiểm tra thành công:

```bash
sudo systemctl enable --now nginx
sudo systemctl reload nginx
```

Vultr Firewall: cho phép TCP 80/443, giữ SSH 22 cho nguồn được phép. Không mở 8080, 18080, 5432, 5433 hoặc 6379 public. Nếu UFW đang active, cho phép `Nginx Full`; kiểm tra rule SSH đang đúng trước mọi thay đổi firewall. GitHub-hosted runner cũng cần được phép kết nối SSH; chỉ whitelist IP laptop sẽ làm CD thất bại.

Trên Cloudflare chọn Full (strict) sau khi origin HTTPS sẵn sàng. Cấu hình toàn zone có thể ảnh hưởng website khác: nếu các site khác chưa tương thích, dùng cấu hình theo hostname phù hợp thay vì đổi toàn zone tùy tiện. [Cloudflare Full (strict)](https://developers.cloudflare.com/ssl/origin-configuration/ssl-modes/full-strict/)

```bash
curl --fail https://urlshortener.zaabinh.id.vn/app/health
curl --fail https://api-staging-dongfinance.zaabinh.id.vn/actuator/health/readiness
```

Không dùng `curl -k` để làm cho kiểm tra pass. Không bật Cache Everything trên API/redirect. Nếu có cache rule tùy chỉnh, bypass API, health và redirect Shortener; request cần đi đến backend để click/expiry có hiệu lực.

## 8. Android gọi Finance staging

Checkout hiện tại có product flavor `staging` với BASE_URL `https://api-staging-dongfinance.zaabinh.id.vn/` và `USE_MOCK=false`. Đây là **product flavor**, không phải build type staging như ví dụ cũ trong docs.

Lúc khảo sát, `android/app/build.gradle.kts` đang có thay đổi chưa commit. Kiểm tra diff, commit/push cấu hình flavor cần dùng trước khi kỳ vọng checkout khác hoặc CI có cùng cấu hình; tài liệu không khẳng định thay đổi local đó đã nằm trên remote develop.

Trên máy developer có Android SDK/JDK phù hợp:

```powershell
cd android
.\gradlew.bat :app:assembleStagingDebug
```

Cài APK stagingDebug lên máy thật/emulator. Kiểm tra login/OTP và request qua HTTPS; không thêm cleartext exception. Android không chạy trong Docker hoặc trên Vultr. Build app và publish APK/Play Store là luồng riêng với deploy backend. Admin web được thêm sau bằng domain/port riêng và CORS đúng origin.

## 9. Một script deploy trên server, hai workflow độc lập

### 9.1. Khóa chung để hai repo không build đồng thời

GitHub `concurrency` chỉ điều phối trong từng repository. Hai repo khác nhau vẫn có thể deploy cùng lúc, nên dùng `flock` chung trên server. Deploy đầu tiên thủ công ở mục 5/6 cũng nên chạy lần lượt, ngoài thời điểm CI đang deploy.

Trên Vultr bằng deploy:

```bash
install -d -m 700 /home/deploy/bin /home/deploy/.local/state/deploy
nano /home/deploy/bin/deploy-app
```

Dán script sau:

```bash
#!/usr/bin/env bash
set -euo pipefail

app="${1:?Expected app name}"
sha="${2:?Expected tested commit SHA}"
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || { echo 'Invalid commit SHA' >&2; exit 2; }

exec 9>/home/deploy/.local/state/deploy/shared.lock
flock -w 900 9 || { echo 'Another deployment is still running' >&2; exit 1; }

case "$app" in
  url-shortener)
    cd /home/deploy/url-shortener
    compose=(docker compose -f compose.yaml -f compose.server.yaml)
    health=http://127.0.0.1:8080/app/health
    ;;
  finance-manager)
    cd /home/deploy/finance-manager-android
    export FINANCE_IMAGE_TAG="$sha"
    compose=(docker compose --env-file .env.staging -f compose.server.yaml)
    health=http://127.0.0.1:18080/actuator/health/readiness
    ;;
  *) echo 'Unsupported application' >&2; exit 2 ;;
esac

git diff --quiet
git diff --cached --quiet
previous_sha="$(git rev-parse HEAD)"
printf '%s %s attempting %s from %s\n' "$(date -u +%FT%TZ)" "$app" "$sha" "$previous_sha" >> /home/deploy/.local/state/deploy/history.log
git fetch origin "$sha"
git checkout --detach "$sha"
"${compose[@]}" config --quiet
"${compose[@]}" build
"${compose[@]}" up -d --no-build --wait --wait-timeout 300
curl --fail --silent --show-error --retry 30 --retry-delay 3 --retry-connrefused --retry-max-time 180 --max-time 5 "$health"
printf '\n'
printf '%s %s healthy %s\n' "$(date -u +%FT%TZ)" "$app" "$sha" >> /home/deploy/.local/state/deploy/history.log
```

```bash
chmod 700 /home/deploy/bin/deploy-app
bash -n /home/deploy/bin/deploy-app
```

Script nằm ngoài repo, nên checkout không thay script giữa phiên deploy. File compose/env trên server phải tồn tại trước khi chạy. Script chỉ kiểm tra HTTP status của health; xác minh payload ở checklist nghiệm thu. Script không tự rollback nếu migration hoặc readiness lỗi; workflow phải báo đỏ và giữ log để xử lý. Build thành công chưa đồng nghĩa deploy thành công.

### 9.2. GitHub Secrets — cấu hình trong cả hai repo

| Secret | Giá trị |
|---|---|
| `DEPLOY_HOST` | `139.180.156.175` |
| `DEPLOY_USER` | `deploy` |
| `DEPLOY_SSH_KEY` | Private SSH key đăng nhập deploy; không có passphrase với mẫu workflow này |
| `DEPLOY_KNOWN_HOSTS` | Dòng public host key server đã xác minh |

Có thể dùng key deploy riêng cho mỗi repo, mỗi public key một dòng trong `authorized_keys`. Private key giữ ở GitHub Secrets/máy cá nhân, không tạo trong repo hoặc commit. Các secrets ứng dụng khác nhau nằm ở từng env file trên server, không đưa vào workflow hoặc APK.

Lấy public host key qua phiên quản trị tin cậy:

```bash
cat /etc/ssh/ssh_host_ed25519_key.pub
```

Secret có dạng `139.180.156.175 ssh-ed25519 AAAA...`. Sau reinstall phải xác minh rồi cập nhật secret trong **cả hai repo**. Host key này khác public key user dùng để đăng nhập.

### 9.3. Job CD dùng chung

Thêm job sau dưới `jobs:` trong workflow CI của **từng repo**. Không thay toàn bộ file hiện có. Ví dụ dưới đây dùng giá trị của Shortener:

```yaml
  deploy:
    needs: smoke
    if: github.event_name == 'push' && github.ref == 'refs/heads/master'
    runs-on: ubuntu-24.04
    timeout-minutes: 40
    concurrency:
      group: staging-deployment
      cancel-in-progress: false
    permissions:
      contents: read
    env:
      DEPLOY_APP: url-shortener
      DEPLOY_HOST: ${{ secrets.DEPLOY_HOST }}
      DEPLOY_USER: ${{ secrets.DEPLOY_USER }}
      DEPLOY_SSH_KEY: ${{ secrets.DEPLOY_SSH_KEY }}
      DEPLOY_KNOWN_HOSTS: ${{ secrets.DEPLOY_KNOWN_HOSTS }}
      DEPLOY_SHA: ${{ github.sha }}
    steps:
      - name: Configure SSH
        shell: bash
        run: |
          set -euo pipefail
          umask 077
          install -m 700 -d ~/.ssh
          printf '%s\n' "$DEPLOY_SSH_KEY" | tr -d '\r' > ~/.ssh/deploy_key
          printf '%s\n' "$DEPLOY_KNOWN_HOSTS" | tr -d '\r' > ~/.ssh/known_hosts
          chmod 600 ~/.ssh/deploy_key ~/.ssh/known_hosts
          if ! ssh-keygen -y -P '' -f ~/.ssh/deploy_key > /dev/null 2>&1; then
            echo 'DEPLOY_SSH_KEY must contain a complete private key without a passphrase, with real line breaks.' >&2
            exit 1
          fi
      - name: Deploy tested commit
        shell: bash
        run: |
          set -euo pipefail
          [[ "$DEPLOY_SHA" =~ ^[0-9a-f]{40}$ ]]
          case "$DEPLOY_APP" in url-shortener|finance-manager) ;; *) exit 2 ;; esac
          ssh -i ~/.ssh/deploy_key \
            -o IdentitiesOnly=yes -o BatchMode=yes \
            -o ConnectTimeout=15 -o StrictHostKeyChecking=yes \
            -o ServerAliveInterval=30 -o ServerAliveCountMax=6 \
            "$DEPLOY_USER@$DEPLOY_HOST" \
            "bash /home/deploy/bin/deploy-app '$DEPLOY_APP' '$DEPLOY_SHA'"
```

Thay giá trị theo bảng:

| Chỗ cấu hình | Shortener | Finance |
|---|---|---|
| File | `.github/workflows/docker-smoke.yml` | `.github/workflows/backend-ci.yml` |
| `needs` | `smoke` | `build-test` |
| Điều kiện ref | `refs/heads/master` | `refs/heads/develop` |
| `DEPLOY_APP` | `url-shortener` | `finance-manager` |

**Shortener:** thay job deploy cũ bằng mẫu này. Job cũ có `cd "$srv/url-shortener/url-shortener"` sai vì `$srv` chưa khai báo; đường dẫn chuẩn nằm trong server script. Giữ job smoke và cleanup của CI nguyên trạng. `needs: smoke` chỉ chờ smoke, không tự chờ workflow frontend/backend riêng trong `ci.yml`; nếu cần tất cả check chặn CD, gom chúng vào cùng workflow/reusable workflow và khai báo đầy đủ `needs` trước khi coi đó là gate production.

**Finance:** workflow hiện chỉ chạy PR/manual. Bổ sung trigger push develop để chính commit sau merge được kiểm tra rồi deploy:

```yaml
on:
  pull_request:
    branches: [develop, main]
  push:
    branches: [develop]
  workflow_dispatch:
```

Đổi workflow-level concurrency hiện có từ `cancel-in-progress: true` sang `false` để push mới không hủy một workflow đang deploy. Job deploy vẫn chỉ chạy push develop, không chạy PR/manual/main. Thêm kiểm tra PostgreSQL/Flyway vào job `build-test` trước deploy, trên runner GitHub có Docker:

```yaml
      - name: Verify PostgreSQL migrations and integration
        run: bash ./mvnw -B -ntp -Ppostgres-it verify
```

Job build-test hiện có working directory `backend`, dùng Java 21; giữ cấu hình đó. Profile postgres-it dùng Testcontainers, không trỏ vào database server. Cân nhắc tăng timeout CI hiện tại nếu integration suite thực tế cần hơn 15 phút. Android CI là luồng riêng; không chạy Gradle Android trên VPS để deploy API. Cập nhật docs CI của Finance khi áp dụng vì chúng hiện ghi chưa có CD.

Sau sửa workflow trên máy cá nhân, review diff rồi stage **đúng file** và push vào nhánh tương ứng. Không dùng `git add .` nếu có env/private key chưa được ignore. Nhánh develop nên nhận thay đổi qua PR và branch protection của Finance. Các thay đổi workflow ở đây là hướng dẫn cần áp dụng; tài liệu này chưa sửa workflow ở hai repository.

## 10. Kiểm tra cả hai ứng dụng sau mỗi lần deploy

Trên server:

```bash
curl --fail http://127.0.0.1:8080/app/health
curl --fail http://127.0.0.1:18080/actuator/health/readiness
docker stats --no-stream
df -h
free -h
```

Từ máy cá nhân hoặc server:

```bash
curl --fail https://urlshortener.zaabinh.id.vn/app/health
curl --fail https://api-staging-dongfinance.zaabinh.id.vn/actuator/health/readiness
```

- Shortener: health healthy; tạo link, Copy qua HTTPS, redirect 302, click tăng, URL hết hạn/deleted không redirect. Health endpoint Shortener là liveness, không tự chứng minh DB/Redis tốt.
- Finance: readiness UP; kiểm tra login/OTP/refresh trên Android stagingDebug, profile staging, migrations thành công; backend trả 401 cho tài nguyên cần auth khi chưa có token. Health không chứng minh quyền truy cập mail provider.
- Khi deploy một repo, kiểm tra health repo còn lại để phát hiện OOM/cạn disk/tác động chung host.
- Không public DB/Redis; kiểm tra port với `sudo ss -lntp` và cấu hình Docker. Nginx là dịch vụ duy nhất cần public 80/443.
- GitHub Actions xanh phải có job deploy thật sự chạy, không phải bị skip. Log server có SHA tương ứng trong `/home/deploy/.local/state/deploy/history.log`.

## 11. Vận hành, backup và rollback

### Xem trạng thái và log đúng project

Shortener:

```bash
cd /home/deploy/url-shortener
docker compose -f compose.yaml -f compose.server.yaml ps
docker compose -f compose.yaml -f compose.server.yaml logs --tail=100 backend frontend
```

Finance:

```bash
cd /home/deploy/finance-manager-android
docker compose --env-file .env.staging -f compose.server.yaml ps
docker compose --env-file .env.staging -f compose.server.yaml logs --tail=100 backend
```

Không chạy Compose từ thư mục khác rồi đoán nó đang quản lý stack nào. Không dùng chung `.env`, project name, volume hoặc database giữa hai app. Không đổi tên project đã có volume mà chưa lập kế hoạch di chuyển dữ liệu.

### Backup trước khi có dữ liệu thật và trước migration

Volume giữ dữ liệu qua container recreation; không phải backup. Vultr automatic backup là lớp bổ sung, vẫn cần backup logic có kiểm tra restore. Ví dụ Finance, chạy bằng deploy trên server, ngoài lúc có job deploy:

```bash
install -d -m 700 /home/deploy/backups
cd /home/deploy/finance-manager-android
umask 077
docker compose --env-file .env.staging -f compose.server.yaml exec -T postgres sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > "/home/deploy/backups/finance-$(date -u +%Y%m%dT%H%M%SZ).dump"
```

Với Shortener dùng cùng `pg_dump`, thay Compose invocation bằng `docker compose -f compose.yaml -f compose.server.yaml` từ thư mục Shortener và tên output riêng. Kiểm tra exit code, dump đọc được bằng `pg_restore --list`, thử restore vào database biệt lập. Copy backup ra khỏi server và bảo vệ dữ liệu nhạy cảm; hướng dẫn này chưa tự tạo lịch backup/retention.

### Rollback ứng dụng

Lấy SHA trước deploy từ history log. Kiểm tra schema còn tương thích trước khi chạy lại server script với app và SHA cũ đã được CI xác minh:

```bash
bash /home/deploy/bin/deploy-app url-shortener SHA_CU_40_KY_TU
# Hoặc cho Finance, sau khi đánh giá tương thích Flyway:
bash /home/deploy/bin/deploy-app finance-manager SHA_CU_40_KY_TU
```

Thay placeholder bằng SHA thật. Script sẽ build lại source cũ; đây không phải rollback image bất biến, vì base images/dependency ngoài lock có thể thay đổi. Finance image được tag theo SHA, nhưng rebuild vẫn có thể tạo nội dung khác; muốn release tái lập mạnh hơn cần build một lần trên CI, push registry và deploy digest. Rollback image/source không undo Flyway hoặc phục hồi dữ liệu; không tự động chạy downgrade schema.

### Lỗi thường gặp

| Triệu chứng | Kiểm tra trước |
|---|---|
| SSH host identification changed | Xác minh host fingerprint qua Console, cập nhật known_hosts và secrets ở cả repo |
| SSH permission denied | Đúng user deploy, đúng private key, public key nằm trong authorized_keys |
| `Load key ... error in libcrypto` | Secret phải chứa toàn bộ private key, không phải `.pub` hoặc đường dẫn; giữ dòng BEGIN/END và xuống dòng thật. Workflow chuẩn hóa CRLF và kiểm tra key trước SSH; secret bị thiếu nội dung vẫn phải nhập lại |
| `sudo` sai owner / UID 1001 | Hệ thống chưa được phục hồi sạch; dừng cấu hình app, dùng Console xử lý server |
| `address already in use` | Shortener host 8080, Finance host 18080; chỉ Nginx giữ 80/443 |
| Cloudflare 521/522 | Origin Nginx, firewall, IP DNS và cổng 443 |
| Cloudflare 525/526 | Key/certificate khớp, SAN đúng hai hostname, hạn chứng chỉ và Full strict |
| Nginx 502 | Curl loopback đúng port, container startup/log; không publish API trực tiếp để chữa tạm |
| Finance không start | JWT key resource/permission GID10001, Resend env, PostgreSQL/Flyway và Redis |
| Finance không gửi OTP | Resend key thật, sender đã xác minh, quyền gửi/giới hạn provider; không chỉ kiểm tra health |
| CD báo `srv: unbound variable` | Bỏ đường dẫn `$srv...` cũ, dùng server script với đường dẫn tuyệt đối |
| CD chạy nhầm app | Kiểm tra DEPLOY_APP, needs, branch condition, history và host port |
| App còn lại chết lúc build | Kiểm tra RAM/OOM/disk, build tuần tự; chuyển build image sang CI nếu host thiếu tài nguyên |

## 12. Checklist hoàn tất

- [ ] Ubuntu sạch; SSH deploy và sudo hoạt động; không còn lỗi owner hệ thống.
- [ ] Hai repo ở hai đường dẫn đúng, thuộc deploy, đã chọn commit qua CI.
- [ ] Docker/Compose/Nginx cài một lần; hai stack không tranh host port.
- [ ] Hai env file, database, Redis và volume riêng; app secrets ngoài Git.
- [ ] Finance có JWT pair cố định đọc được bởi UID/GID container và cấu hình email thật.
- [ ] Hai origin health đạt, Finance Flyway/readiness đạt.
- [ ] Hai DNS record Proxied, HTTPS Full strict, chứng chỉ đúng hostname.
- [ ] Shortener tạo/copy/redirect được; Android stagingDebug gọi API Finance thật.
- [ ] Hai repo có đúng GitHub Secrets và trusted server host key mới.
- [ ] CD chạy sau CI của đúng commit/nhánh; flock ngăn hai repo build đồng thời.
- [ ] Một app deploy không làm app còn lại mất health.
- [ ] Có backup ngoài server, restore thử và rollback phù hợp schema trước khi dùng dữ liệu thật.

## 13. Nguồn đối chiếu

- [Docker Engine trên Ubuntu](https://docs.docker.com/engine/install/ubuntu/).
- [Compose merge, reset và override](https://docs.docker.com/reference/compose-file/merge/).
- [Cloudflare Origin CA](https://developers.cloudflare.com/ssl/origin-configuration/origin-ca/).
- [Cloudflare Full strict](https://developers.cloudflare.com/ssl/origin-configuration/ssl-modes/full-strict/).
- [GitHub deployment environments](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments).
- Source Shortener: `compose.yaml`, `frontend/lib/api.js`, `frontend/.dockerignore`, `.github/workflows/docker-smoke.yml`.
- Source Finance: `docker-compose.yml`, `backend/Dockerfile`, `AuthenticationConfig.java`, `ResendEmailSenderService.java`, `application.yml`, `android/app/build.gradle.kts`, `.github/workflows/backend-ci.yml`.
