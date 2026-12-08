# Lệnh demo seminar — 3 chương

Chạy **PowerShell tại thư mục gốc project**, Docker Desktop ở chế độ Linux containers. Chỉ demo ở cuối mỗi chương: chương 1 sau slide 13, chương 2 sau slide 18, chương 3 sau slide 23; phần ứng dụng trên slide 24 có thể trình bày ngay sau đó.

Luồng này dùng source hiện tại trên `master`, cổng frontend **18080**, backend **18001**, tên `cmd-demo-*`. Các tên này phải chưa tồn tại ở lần chạy đầu. Script `.\demo` vẫn replay checkpoint lịch sử theo [runbook cũ](docs/SEMINAR_SLIDE_RUNBOOK.md); luồng thủ công bên dưới là kịch bản ba chương mới.

## Chuẩn bị trước buổi demo

### Database trên host cho chương 1

PostgreSQL phải chạy sẵn, có database và tài khoản cho demo. Backend trong container truy cập qua `host.docker.internal:<cổng host>`. Địa chỉ `localhost` bên trong backend là chính container backend.

Nếu chưa có PostgreSQL trên host, có thể chuẩn bị một container publish cổng để mô phỏng dịch vụ database trên host:

```powershell
docker run -d --name cmd-demo-hostdb -p 15432:5432 -e POSTGRES_USER=demo -e POSTGRES_PASSWORD=demo_password -e POSTGRES_DB=url_shortener postgres:17-alpine
docker exec cmd-demo-hostdb pg_isready -h 127.0.0.1 -U demo -d url_shortener
```

Chờ `accepting connections` trước khi tiếp tục; chạy lại `pg_isready` nếu database chưa sẵn sàng. Backend chương 1 vẫn đi qua **cổng host 15432**, không gọi container này qua network riêng. Tài khoản `demo/demo_password` chỉ dùng local.

### Chuẩn bị hai file env

Chỉ copy file mẫu nếu chưa có file tương ứng:

```powershell
if (!(Test-Path backend/.env.docker)) {
    Copy-Item backend/.env.docker.example backend/.env.docker
}
if (!(Test-Path backend/.env.docker2)) {
    Copy-Item backend/.env.docker2.example backend/.env.docker2
}
```

Mở hai file để kiểm tra trước buổi trình bày. `.env.docker` phải khớp database đang chạy trên host; nếu dùng database riêng, sửa user, password, port và database name. Password có ký tự đặc biệt cần URL-encode khi đặt trong `DATABASE_URL`.

| Biến | `backend/.env.docker` — chương 1 | `backend/.env.docker2` — chương 2 |
|---|---|---|
| `DATABASE_URL` | `postgresql+psycopg://demo:demo_password@host.docker.internal:15432/url_shortener` | `postgresql+psycopg://demo:demo_password@postgres:5432/url_shortener` |
| `REDIS_URL` | `redis://127.0.0.1:6379/0` | `redis://127.0.0.1:6379/0` |
| `BASE_URL` | `http://localhost:18080` | `http://localhost:18080` |
| `CORS_ORIGINS` | `http://localhost:18080` | `http://localhost:18080` |
| `OWNER_COOKIE_SECURE` | `false` | `false` |

Chương 1–2 chưa chạy Redis: ứng dụng fallback về PostgreSQL khi cache không kết nối được. Chương 3 thêm Redis. Hai file env thật đã được `.gitignore` loại trừ; repository chỉ chứa file mẫu.

## Chương 1 — Backend + frontend, port mapping, database trên host

**1. Build hai image:**

```powershell
docker build -t url-shortener-backend:cmd-demo ./backend
docker build -t url-shortener-frontend:cmd-demo ./frontend
```

**2. Chạy backend với `.env.docker`, publish cổng 18001:**

```powershell
docker run -d --name cmd-demo-be --env-file ./backend/.env.docker -p 18001:8000 url-shortener-backend:cmd-demo
docker logs --tail 15 cmd-demo-be
curl.exe http://localhost:18001/app/health
```

Chờ log `Application startup complete`, health trả HTTP 200. Backend tự tạo/migrate bảng trên database đã cấu hình. Nếu lỗi kết nối, kiểm tra database host và `.env.docker` trước khi tiếp tục.

**3. Chạy frontend, publish cổng 18080:**

```powershell
docker run -d --name cmd-demo-fe -p 18080:8080 -v "${PWD}/docker/nginx.host.conf:/etc/nginx/conf.d/default.conf:ro" url-shortener-frontend:cmd-demo
docker port cmd-demo-be
docker port cmd-demo-fe
curl.exe http://localhost:18080/app/health
```

Mở **http://localhost:18080**, tạo link `example.com`, copy và mở link để kiểm tra redirect.

Kết quả: cả hai container có port mapping. Nginx dùng file bind mount `docker/nginx.host.conf` để gọi `host.docker.internal:18001`; backend gọi database qua `host.docker.internal`. Chưa tạo network riêng. Nginx trong image lắng nghe `8080`, backend lắng nghe `8000`.

**4. Quan sát lifecycle và cache build:**

```powershell
docker ps --filter name=cmd-demo
docker restart cmd-demo-be
docker build -t url-shortener-backend:cmd-demo ./backend
```

Container restart; lần build tiếp theo có các bước `CACHED` nếu source không đổi. Đây là **cache build image**, khác Redis cache ở chương 3.

## Chương 2 — Network + volume, `.env.docker2`, tạo lại container

**1. Dừng và xóa hai container ứng dụng chương 1:**

```powershell
docker stop cmd-demo-fe cmd-demo-be
docker rm cmd-demo-fe cmd-demo-be
```

Chưa xóa database host. Chương 2 dùng database mới trong volume riêng; dữ liệu chương 1 không tự chuyển sang.

**2. Tạo network, volume và PostgreSQL:**

```powershell
docker network create cmd-demo-net
docker volume create cmd-demo-pg-data
docker run -d --name cmd-demo-db --network cmd-demo-net --network-alias postgres -e POSTGRES_USER=demo -e POSTGRES_PASSWORD=demo_password -e POSTGRES_DB=url_shortener -v cmd-demo-pg-data:/var/lib/postgresql/data postgres:17-alpine
docker exec cmd-demo-db pg_isready -h 127.0.0.1 -U demo -d url_shortener
```

Chờ `accepting connections`. PostgreSQL không publish port; backend sẽ gọi bằng DNS `postgres:5432`.

**3. Chạy lại backend bằng `.env.docker2`, frontend dùng cấu hình mặc định:**

```powershell
docker run -d --name cmd-demo-be --network cmd-demo-net --network-alias backend --env-file ./backend/.env.docker2 -p 18001:8000 url-shortener-backend:cmd-demo
docker run -d --name cmd-demo-fe --network cmd-demo-net -p 18080:8080 url-shortener-frontend:cmd-demo
docker logs --tail 15 cmd-demo-be
curl.exe http://localhost:18080/app/health
docker network inspect cmd-demo-net
```

Chờ backend khởi động xong rồi kiểm tra health. Nginx gọi `backend:8000`; backend gọi `postgres:5432`. Cổng `18001` được giữ để gọi backend từ host; giao tiếp giữa container dùng cổng nội bộ và tên DNS.

**4. Tạo dữ liệu, xem bảng:**

Trên **http://localhost:18080**, tạo link `example.com` với public short code `chapter2`: link công khai là `http://localhost:18080/chapter2`. Mã phải chưa được ai sử dụng; nếu đã có, chọn mã khác và dùng mã đó trong các bước query. Sau đó:

```powershell
docker exec cmd-demo-db psql -U demo -d url_shortener -c '\dt'
docker exec cmd-demo-db psql -U demo -d url_shortener -c 'SELECT short_code, legacy_code, original_url, click_count FROM urls;'
```

Có dòng `chapter2`; `legacy_code` là mã công khai trong URL. Mở link rồi query lại để thấy số lượt truy cập tăng.

**5. Xóa và tạo lại cả backend lẫn PostgreSQL, gắn lại volume:**

```powershell
docker stop cmd-demo-be cmd-demo-db
docker rm cmd-demo-be cmd-demo-db
docker run -d --name cmd-demo-db --network cmd-demo-net --network-alias postgres -e POSTGRES_USER=demo -e POSTGRES_PASSWORD=demo_password -e POSTGRES_DB=url_shortener -v cmd-demo-pg-data:/var/lib/postgresql/data postgres:17-alpine
docker exec cmd-demo-db pg_isready -h 127.0.0.1 -U demo -d url_shortener
```

Chờ `accepting connections`, rồi chạy:

```powershell
docker run -d --name cmd-demo-be --network cmd-demo-net --network-alias backend --env-file ./backend/.env.docker2 -p 18001:8000 url-shortener-backend:cmd-demo
docker exec cmd-demo-db psql -U demo -d url_shortener -c 'SELECT short_code, original_url FROM urls;'
curl.exe http://localhost:18080/app/health
```

Kết quả: dữ liệu `chapter2` còn nguyên. Chờ health trả 200 rồi refresh trình duyệt và mở lại link. Nginx có thể cần khoảng 10 giây để cập nhật DNS của backend mới. Volume giữ dữ liệu dù container bị xóa.

**6. Phân biệt volume và backup bằng `pg_dump` + restore:**

```powershell
New-Item -ItemType Directory -Force .seminar/backups
docker exec cmd-demo-db pg_dump -U demo -d url_shortener -Fc -f /tmp/chapter2.dump
docker cp cmd-demo-db:/tmp/chapter2.dump .seminar/backups/chapter2.dump
docker cp .seminar/backups/chapter2.dump cmd-demo-db:/tmp/chapter2-restore.dump
docker exec cmd-demo-db createdb -U demo chapter2_restore
docker exec cmd-demo-db pg_restore -U demo -d chapter2_restore --exit-on-error /tmp/chapter2-restore.dump
docker exec cmd-demo-db psql -U demo -d chapter2_restore -c 'SELECT short_code, original_url FROM urls;'
```

Có file backup trên host; database `chapter2_restore` có dòng `chapter2`. `createdb` chỉ chạy một lần cho tên này. Volume là dữ liệu đang sử dụng; dump là bản sao riêng để khôi phục. Dùng `docker cp` để giữ nguyên file nhị phân qua PowerShell.

## Chương 3 — Compose local, cache MISS/HIT, mở rộng lên Vultr

### 1. Chạy toàn bộ stack local bằng Compose

```powershell
docker stop cmd-demo-fe cmd-demo-be cmd-demo-db
$env:SEMINAR_HTTP_PORT = '18080'
$env:OWNER_COOKIE_SECURE = 'false'
docker compose -f compose.yaml -p cmd-demo-app up -d --build --wait --wait-timeout 180
docker compose -f compose.yaml -p cmd-demo-app ps
curl.exe http://localhost:18080/app/health
docker compose -f compose.yaml -p cmd-demo-app exec redis redis-cli PING
```

Bốn service healthy, Redis trả `PONG`. Compose cấu hình database/Redis bằng tên service; không dùng `.env.docker2` ở bước này. Volume Compose tách biệt chương 2 nên cần tạo link mới.

### 2. Demo cache MISS rồi HIT

Tạo link mới trên **http://localhost:18080** nhưng **chưa mở link**. Để trống public short code để nhận mã ngẫu nhiên 8 ký tự, hoặc nhập mã công khai chưa được ai sử dụng. Copy URL và gán vào biến sau, thay `Ab12Cd34` bằng mã thật vừa nhận:

```powershell
$shortUrl = 'http://localhost:18080/Ab12Cd34'
curl.exe -s -o NUL -w '%{http_code}' $shortUrl
docker compose -f compose.yaml -p cmd-demo-app logs --tail 20 backend
```

Lần đầu trả `302`; log có `[REDIS] Cache MISS`, `[DATABASE] Query PostgreSQL`, `[REDIS] Cached`.

```powershell
curl.exe -s -o NUL -w '%{http_code}' $shortUrl
docker compose -f compose.yaml -p cmd-demo-app logs --tail 10 backend
docker compose -f compose.yaml -p cmd-demo-app exec redis redis-cli --scan --pattern 'url:*'
```

Lần hai vẫn `302`; log có `[REDIS] Cache HIT`. `curl` không dùng `-L` nên không đi theo redirect ra website đích. Với mã ví dụ, xem giá trị và thời gian sống bằng:

```powershell
docker compose -f compose.yaml -p cmd-demo-app exec redis redis-cli GET url:Ab12Cd34
docker compose -f compose.yaml -p cmd-demo-app exec redis redis-cli TTL url:Ab12Cd34
```

Thay mã ví dụ bằng mã thật trong cả hai lệnh. `GET` trả URL gốc, `TTL` là số giây còn lại. Cache HIT vẫn cập nhật lượt truy cập và kiểm tra hiệu lực trong PostgreSQL; không có nghĩa database hoàn toàn không được truy cập.

Nếu đã mở link trước đó, chỉ xóa key của link demo để làm lại MISS → HIT:

```powershell
docker compose -f compose.yaml -p cmd-demo-app exec redis redis-cli DEL url:Ab12Cd34
```

### 3. Deploy nhanh lên Vultr đã cấu hình sẵn

Dùng server hiện có **139.180.156.175**, user `deploy`, repository `/home/deploy/url-shortener`, domain **https://urlshortener.zaabinh.id.vn**. Giả định Docker, Nginx, DNS/TLS, file `.env` và `compose.override.yaml` đã được cấu hình. Hướng dẫn cài mới xem [deployment dùng chung server](docs/VULTR_SHARED_SERVER_DEPLOYMENT.md).

**Cách ngắn nhất khi CI/CD đang hoạt động:** push commit lên `master`; workflow `Docker smoke` kiểm thử rồi tự deploy lên Vultr. Mở GitHub Actions để theo dõi. Không chạy deploy thủ công đồng thời với workflow.

**Nếu cần trình diễn deploy thủ công:** SSH từ máy cá nhân, dùng đường dẫn tới private key hiện có:

```powershell
ssh -o IdentitiesOnly=yes -i ./vultr-actions deploy@139.180.156.175
```

Sau khi SSH, các lệnh sau chạy bằng **Bash trên Vultr**. Kiểm tra working tree sạch trước khi đổi nhánh; workflow trước đó có thể để checkout ở detached HEAD:

```bash
cd /home/deploy/url-shortener
git status --short
git fetch origin master
git switch master
git pull --ff-only origin master
docker compose -f compose.yaml -f compose.override.yaml config --quiet
docker compose -f compose.yaml -f compose.override.yaml up -d --build --wait --wait-timeout 300
docker compose -f compose.yaml -f compose.override.yaml ps
curl --fail http://127.0.0.1:8080/app/health
curl --fail https://urlshortener.zaabinh.id.vn/app/health
```

Kết quả: stack healthy và health public HTTP 200. Trên server, override phải đặt `BASE_URL`/`CORS_ORIGINS` thành `https://urlshortener.zaabinh.id.vn`, `OWNER_COOKIE_SECURE=true`; frontend chỉ bind `127.0.0.1:8080` để Nginx host nhận HTTPS. Giữ project Compose hiện tại để dùng lại volume, không thêm `-p cmd-demo-app` trên server.

Đây là cập nhật ứng dụng trên server đã chuẩn bị sẵn; database được migrate lúc backend khởi động. Không chạy `down -v` khi deploy. Mở website, tạo và mở một link để kết thúc demo.

## Dọn demo local sau buổi trình bày

```powershell
docker compose -f compose.yaml -p cmd-demo-app down
docker rm cmd-demo-fe cmd-demo-be cmd-demo-db
docker network rm cmd-demo-net
Remove-Item Env:SEMINAR_HTTP_PORT
Remove-Item Env:OWNER_COOKIE_SECURE
```

Các container chạy thủ công đã được stop ở đầu chương 3. Lệnh trên giữ volume PostgreSQL chương 2, volume Compose và file backup. Nếu có tạo database host mô phỏng ở phần chuẩn bị, dừng bằng `docker stop cmd-demo-hostdb`; không dừng database host riêng của bạn.

Chỉ khi muốn xóa dữ liệu demo: `docker volume rm cmd-demo-pg-data` xóa dữ liệu chương 2; `docker compose -f compose.yaml -p cmd-demo-app down -v` xóa dữ liệu Compose local.
