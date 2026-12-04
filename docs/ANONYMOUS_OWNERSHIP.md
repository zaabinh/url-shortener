# Ownership không cần đăng nhập

Mỗi trình duyệt nhận cookie ngẫu nhiên từ `POST /api/session`. Backend lưu SHA-256
của token trên từng link. List, phân trang và delete lọc theo owner trong SQL;
redirect và đếm click vẫn công khai. Index theo owner, created_at và id hỗ trợ
truy vấn riêng từng client, không tải toàn bộ bảng về để lọc.

Cookie có HttpOnly, SameSite=Lax, Path=/ và không đặt Domain. Trên HTTPS, cookie
`__Host-urlshortener_owner` có Secure, tách khỏi Finance trên subdomain khác.
Backend kiểm tra Origin cho session/create/delete. CORS_ORIGINS chỉ chứa các
frontend tin cậy, không dùng wildcard.

Thời hạn cookie là 180 ngày, gia hạn khi mở lại trang. Xoá cookie, dùng ẩn danh,
đổi trình duyệt hoặc hết hạn cookie sẽ mất quyền quản lý link đã tạo. Redirect
vẫn hoạt động đến khi link hết hạn. Không có tài khoản nên không có khôi phục
quyền quản lý. Không chia sẻ cookie hoặc đưa vào log.

Link từ trước khi có ownership giữ owner NULL: vẫn redirect và đếm click nhưng
không xuất hiện trong danh sách cá nhân, không thể tự nhận quyền sở hữu.

Unique key là `(owner_token_hash, short_code)`. Hai trình duyệt khác nhau có thể
cùng tạo `abc`; trùng trong cùng trình duyệt trả 409. Link mới dùng
`/u/{owner_id}/abc`. owner_id công khai được tạo từ hash có tiền tố riêng, tách
khỏi cookie và hash credential trong database. API trả `short_path` cho create/list;
frontend dùng đường dẫn này để copy, Go và hiển thị link.

Migration thêm owner_public_id và legacy_code, bỏ unique toàn cục trên short_code,
tạo unique index cho owner/code, public namespace/code và alias cũ. Mọi link tồn
tại trước migration này giữ alias `/abc`, bao gồm các link đã có owner. Chỉ link
mới dùng namespace; chạy lại migration không tự tạo alias cũ cho link mới. Link
cũ của owner khác không chặn `abc` trong namespace của bạn. Cache, redirect,
click và delete đều được tách theo đúng link.

## Vultr: compose.yaml + compose.override.yaml

Trong `/home/deploy/url-shortener/.env`, thêm hoặc sửa đúng một dòng:

```dotenv
OWNER_COOKIE_SECURE=true
```

Trong `services.backend.environment` của **compose.override.yaml đang dùng**,
giữ các giá trị khác và bảo đảm có:

```yaml
BASE_URL: https://urlshortener.zaabinh.id.vn
CORS_ORIGINS: https://urlshortener.zaabinh.id.vn
OWNER_COOKIE_SECURE: "true"
```

Không cần secret mới, mở port hay database/Redis riêng. Không đặt Cookie Domain
chung cho zaabinh.id.vn. Cloudflare dùng Full (strict), bypass cache cho `/api/*`,
health và redirect. Frontend/API dùng chung domain để Safari không phụ thuộc
cookie bên thứ ba.

Sau khi thay đổi được push lên master, chạy bằng user deploy:

```bash
cd /home/deploy/url-shortener
git pull --ff-only origin master
docker compose -f compose.yaml -f compose.override.yaml config --quiet
docker compose -f compose.yaml -f compose.override.yaml up -d --build --wait --wait-timeout 300
docker compose -f compose.yaml -f compose.override.yaml logs --tail=60 backend
curl --fail https://urlshortener.zaabinh.id.vn/app/health
```

Backend tự chạy `python -m app.db.migrate` trước Uvicorn: thêm cột/index nếu chưa
có, chạy lại được, giữ dữ liệu. Database user cần quyền ALTER bảng urls. Không
chạy `down -v`. Nếu override có `command:` riêng để chạy Uvicorn, bỏ command đó
hoặc thêm migration trước Uvicorn như Dockerfile hiện tại.

Kiểm tra session qua HTTPS; file cookie là thông tin xác thực và được xoá sau đó:

```bash
cookie_file=$(mktemp)
chmod 600 "$cookie_file"
curl --fail -c "$cookie_file" -X POST https://urlshortener.zaabinh.id.vn/api/session
curl --fail -b "$cookie_file" https://urlshortener.zaabinh.id.vn/api/urls
rm -- "$cookie_file"
```

Trình duyệt A tạo link rồi refresh: link vẫn trong danh sách. Trình duyệt B hoặc
cửa sổ ẩn danh có danh sách riêng trống; mở short link của A vẫn redirect. Xoá
bằng A rồi mở short link: trả 404. Kiểm tra ô ngày giờ trên Safari iPhone cả khi
xoay ngang; WebKit trên máy tính không thay thế kiểm tra iOS thật.

## Local HTTP và API client

Compose mặc định OWNER_COOKIE_SECURE=false cho demo HTTP. Backend chạy trực tiếp
dùng backend/.env.example hoặc thêm giá trị false vào backend/.env. Production
HTTPS dùng true. Đổi giá trị này đổi tên cookie và tạo owner mới; cấu hình HTTPS
trước khi nhận link thật.

API client phải lưu Set-Cookie từ POST /api/session và gửi lại ở list/create/delete.
Frontend dùng một lần bootstrap chung cho request đồng thời, tránh tạo hai owner
khi vừa tải danh sách vừa tạo link.
