# Lệnh demo theo từng chương — Seminar Docker

Chạy bằng **PowerShell** tại thư mục gốc `url-shortener`, sau khi mở Docker Desktop. Chỉ chuyển sang terminal **ở cuối mỗi chương**. Chạy lần lượt chương 1–4 bằng source hiện tại trên `master`.

Demo dùng cổng **18080** và tên `cmd-demo-*`, tách khỏi ứng dụng đang chạy ở `localhost:3000`. Các tên demo phải chưa tồn tại ở lần chạy đầu.

Để tự động quay về source của từng checkpoint, hiện lệnh và kết quả, dùng `.\demo 1` đến `.\demo 4` **thay cho luồng thủ công bên dưới**. Xem [kịch bản theo slide](docs/SEMINAR_SLIDE_RUNBOOK.md).

## Chương 1 — Docker Fundamentals (demo sau slide 13)

**Build image frontend:**

```powershell
docker build -t url-shortener-frontend:cmd-demo ./frontend
docker image ls url-shortener-frontend
```

Kết quả: có image `url-shortener-frontend:cmd-demo`.

**Chạy container chưa publish port:**

```powershell
docker run -d --name cmd-demo-fe url-shortener-frontend:cmd-demo
docker ps --filter name=cmd-demo-fe
docker port cmd-demo-fe
```

Container chạy nhưng `docker port` không xuất mapping ra host. Chưa truy cập được qua cổng host của container này.

**Tạo lại container có port mapping:**

```powershell
docker stop cmd-demo-fe
docker rm cmd-demo-fe
docker run -d -p 18080:8080 --name cmd-demo-fe url-shortener-frontend:cmd-demo
docker port cmd-demo-fe
curl.exe -I http://localhost:18080/
```

Mở **http://localhost:18080**: thấy giao diện; chưa rút gọn được vì backend chưa chạy. Mapping `18080:8080`: cổng host bên trái, Nginx trong container bên phải. Không dùng `3000:3000` với image này.

**Quan sát lifecycle và build cache:**

```powershell
docker logs --tail 10 cmd-demo-fe
docker restart cmd-demo-fe
docker build -t url-shortener-frontend:cmd-demo ./frontend
```

Container khởi động lại; lần build thứ hai có các bước `CACHED` nếu source không đổi.

## Chương 2 — Network & Volume (demo sau slide 18)

**Tạo mạng và gọi frontend bằng tên container:**

```powershell
docker network create cmd-demo-net
docker network connect cmd-demo-net cmd-demo-fe
docker run --rm --network cmd-demo-net alpine:3.22 wget -q -O /dev/null http://cmd-demo-fe:8080/
docker network inspect cmd-demo-net
```

`wget` kết thúc thành công, không in nội dung vì ghi vào `/dev/null`; network có `cmd-demo-fe`. Container cùng mạng gọi nhau bằng tên DNS và cổng nội bộ `8080`, không cần port mapping giữa chúng.

`host.docker.internal` dùng khi container gọi dịch vụ **trên host** ở Docker Desktop. Container gọi container cùng mạng thì dùng tên container hoặc service.

**Ghi dữ liệu vào named volume:**

```powershell
docker volume create cmd-demo-data
docker run --name cmd-demo-writer -v cmd-demo-data:/data alpine:3.22 sh -c "echo seminar > /data/note.txt"
docker rm cmd-demo-writer
docker run --rm -v cmd-demo-data:/data:ro alpine:3.22 cat /data/note.txt
```

Kết quả: vẫn in `seminar` dù container ghi đã bị xóa. Volume tồn tại độc lập với container.

**Tạo bản sao ra host để phân biệt volume và backup:**

```powershell
New-Item -ItemType Directory -Force .seminar/backups
docker create --name cmd-demo-backup -v cmd-demo-data:/data:ro alpine:3.22
docker cp cmd-demo-backup:/data/note.txt .seminar/backups/cmd-note.txt
docker rm cmd-demo-backup
Get-Content .seminar/backups/cmd-note.txt
```

Host có bản sao `cmd-note.txt`, nội dung `seminar`. Volume giữ dữ liệu đang sử dụng; backup là bản sao riêng để khôi phục. Đây là demo sao chép **file tĩnh**; database đang chạy cần công cụ phù hợp như `pg_dump`.

## Chương 3 — Compose & Integration (demo sau slide 23)

**Nhường cổng 18080 và chạy cả ứng dụng bằng Compose:**

```powershell
docker stop cmd-demo-fe
$env:SEMINAR_HTTP_PORT = '18080'
$env:OWNER_COOKIE_SECURE = 'false'
docker compose -f compose.yaml -p cmd-demo-app up -d --build --wait
docker compose -f compose.yaml -p cmd-demo-app ps
curl.exe http://localhost:18080/app/health
```

PostgreSQL, Redis, backend và frontend đều healthy; health API trả HTTP 200. Mở **http://localhost:18080** để dùng đầy đủ ứng dụng.

`-f compose.yaml` giúp demo local không tự nạp `compose.override.yaml` của server. `OWNER_COOKIE_SECURE=false` dùng cho HTTP local; server HTTPS dùng `true`.

**Quan sát Redis và DNS giữa các service:**

```powershell
docker compose -f compose.yaml -p cmd-demo-app exec redis redis-cli PING
docker compose -f compose.yaml -p cmd-demo-app exec backend python -c "import socket; print(socket.gethostbyname('postgres')); print(socket.gethostbyname('redis'))"
docker compose -f compose.yaml -p cmd-demo-app logs --tail 15 backend
```

Redis trả `PONG`; backend phân giải được tên service `postgres` và `redis`. Database và Redis không cần publish port ra host.

## Chương 4 — Demo ứng dụng (slide 24)

**Demo trình duyệt tại http://localhost:18080:**

1. Nhập `example.com`, đặt custom code `demo`, tạo link; ứng dụng tự thêm `https://`.
2. Copy và mở link mới: URL công khai có mã 8 ký tự, không hiện owner ID.
3. Mở cửa sổ ẩn danh: danh sách link riêng; vẫn tạo được custom code `demo` với một URL công khai khác.
4. Quay về cửa sổ đầu để tiếp tục demo dữ liệu. Giữ nguyên cửa sổ và cookie này.

**Sau khi mở link ngắn, xem cache:**

```powershell
docker compose -f compose.yaml -p cmd-demo-app exec redis redis-cli --scan --pattern 'url:*'
```

Thấy key redirect sau khi mở link. Redis là cache; PostgreSQL lưu dữ liệu chính.

**Chứng minh dữ liệu còn sau khi tạo lại container:**

```powershell
docker compose -f compose.yaml -p cmd-demo-app down
docker compose -f compose.yaml -p cmd-demo-app up -d --wait
docker compose -f compose.yaml -p cmd-demo-app ps
```

Refresh cửa sổ trình duyệt đầu: link vẫn trong danh sách và vẫn mở được. `down` không có `-v` nên giữ volume PostgreSQL. Redis không bật persistence nên cache có thể mất rồi được tạo lại khi truy cập.

## Chương 5 — Tổng kết & Q&A (slide 25–30)

Không cần demo mới. Dùng kết quả vừa thấy để giải thích image/container, port mapping, DNS nội bộ, volume/backup và Compose.

## Dọn môi trường sau buổi trình bày

Gỡ container và network demo, giữ volume cùng bản sao trên host:

```powershell
docker compose -f compose.yaml -p cmd-demo-app down
docker rm cmd-demo-fe
docker network rm cmd-demo-net
Remove-Item Env:SEMINAR_HTTP_PORT
Remove-Item Env:OWNER_COOKIE_SECURE
```

Nếu muốn **xóa cả dữ liệu demo Compose**, thay `down` bằng `down -v`. Xóa riêng volume file minh họa bằng `docker volume rm cmd-demo-data`. Chỉ xóa khi không còn cần dữ liệu đó.
