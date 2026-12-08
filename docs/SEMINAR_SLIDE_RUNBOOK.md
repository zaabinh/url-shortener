# Hướng dẫn thuyết trình và demo theo Seminar_N1.pdf

Tài liệu này đối chiếu với **Seminar_N1.pdf, 30 trang**. Số trang bên dưới là
thứ tự trang trong PDF. Quy tắc trình bày: nói hết lý thuyết của một chương rồi
mới chuyển sang source/terminal; kết thúc demo thì trở lại slide của chương sau.
Không chạy demo xen giữa từng slide.

Kịch bản terminal thủ công mới nằm trong [cmd.md](../cmd.md): chương 1 chạy backend/frontend
với port mapping và database trên host; chương 2 chuyển database vào network/volume;
chương 3 chạy Compose, xem cache MISS/HIT rồi cập nhật Vultr. Tài liệu bên dưới và
`.\demo` vẫn mô tả cách replay các checkpoint lịch sử.

## 1. Bản đồ slide và demo

| Chương | Slide trình bày | Thời điểm chuyển sang demo | Lệnh | Các phase được chạy |
|---|---|---|---|---|
| Mở đầu | 1–2 | Không demo | — | — |
| 1. Docker Fundamentals | 3–13 | Sau khi nói xong trang 13, trước trang 14 | `.\demo 1` | 01 → 02 → 03 → 04 |
| 2. Network và Volume | 14–18 | Sau khi nói xong trang 18, trước trang 19 | `.\demo 2` | 05 → 06 → 07 |
| 3. Compose và tích hợp | 19–23 | Sau khi nói xong trang 23, trước trang 24 | `.\demo 3` | 08 → 09 → 10 |
| 4. Demo ứng dụng | 24 | Giữ trang 24 làm trang dẫn, rồi chuyển sang trình duyệt/terminal | `.\demo 4` | 11 |
| 5. Tổng kết | 25–30 | Không thêm thí nghiệm; kết luận và hỏi đáp | — | — |

Chương 4 chỉ có một slide dẫn nên phần nội dung chính là demo ứng dụng hoàn chỉnh.
Chương 5 không có kiến thức kỹ thuật mới cần demo. Script không tự chạy chương
tiếp theo: người trình bày chủ động gọi lệnh ở đúng mốc.

## 2. Chuẩn bị trước buổi trình bày

Chạy trên **máy Windows của người demo**, mở Docker Desktop ở chế độ Linux
containers. Dùng PowerShell 5.1 hoặc 7, Git, Python và Docker Compose 2.24.4+.
Các lệnh dưới đây chạy từ thư mục gốc repository.

```powershell
git switch master
git pull --ff-only origin master
git fetch origin --tags
docker version
docker compose version
python --version
git tag --list 'seminar/*'

# Python này chạy các HTTP smoke test; các chương 1–4 không cần PostgreSQL trên host.
if (-not (Test-Path backend/.venv/Scripts/python.exe)) {
    python -m venv backend/.venv
}

powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/seminar/test-scripts.ps1
.\demo -ListSteps
```

Phải có đủ tag từ `seminar/00-local` đến `seminar/11-final`. Không checkout tag
trong cửa sổ chính. `master` chứa bộ điều khiển mới nhất; source lịch sử được đặt
riêng tại `.seminar/source`. Các tag không bị thay đổi.
Chỉ dùng một phiên chạy replay tại một thời điểm trong cùng thư mục controller.
Nếu báo `Another replay is using this source`, chờ phiên kia hoàn tất; không
checkout thủ công `.seminar/source` trong lúc script đang build hoặc kiểm thử.

Mở sẵn ba cửa sổ: PDF, PowerShell, trình duyệt. Mở thêm `.seminar/source` bằng
editor sau khi đã chuẩn bị checkpoint đầu tiên:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/seminar/run.ps1 -Phase 1 -SourceOnly -NonInteractive
# Nếu có VS Code trên PATH:
code .seminar/source
```

Editor phải mở thư mục replay này khi giải thích source. Nếu mở thư mục `backend`
của checkout chính, bạn sẽ thấy ứng dụng hiện tại thay vì source đang được demo.
Giữ editor mở: file sẽ thay đổi theo checkpoint; không sửa/lưu source trong lúc chạy.

### Tài nguyên và cổng mặc định

| Thành phần | Giá trị |
|---|---|
| Compose project | `url-shortener-replay` |
| Prefix container thủ công | `seminar-replay` |
| Backend thủ công, chương 1–2 | `http://localhost:18001` |
| PostgreSQL thủ công | `127.0.0.1:15433` |
| Giao diện qua Nginx, chương 3–4 | `http://localhost:18080` |
| Source demo | `.seminar/source` |
| Cấu hình cổng riêng cho replay | `.seminar/compose.replay.yaml` |

Slide dùng cổng minh họa `8001`/`8080`; script dùng `18001`/`18080` để giảm
xung đột với ứng dụng đang chạy. Cổng **bên trong container** vẫn là `8000`/`8080`.
Khi chỉ vào slide, nói rõ “cổng bên trái là cổng host; hôm nay nhóm dùng cổng 18001”.

Đây là demo local. Không chạy script reset trên server Vultr đang phục vụ website.
Các bước volume cố ý xóa dữ liệu của database demo. Image và build cache vẫn dùng
chung trong Docker; project/prefix tách riêng container, network và volume.

### Tập trước và làm nóng cache

Chạy đủ bốn chương một lần trước buổi trình bày để tải image, dependency và kiểm
tra cổng. Lần đầu có thể lâu do mạng; đo thời gian trên máy thật sau khi có cache.

```powershell
1..4 | ForEach-Object {
    & .\demo.cmd $_ -NonInteractive
    if ($LASTEXITCODE -ne 0) { throw "Dừng tập thử ở chương $_; đọc lỗi trước khi chạy tiếp." }
}
```

Trước lần tập đầu tiên, nếu tên tài nguyên đã tồn tại thì xem preview reset bên
dưới, xác nhận đó là dữ liệu seminar của mình rồi mới xóa. Sau lượt tập, reset lại
để buổi trình bày bắt đầu từ trạng thái sạch; giữ image/cache để không tải lại.

```powershell
# Xem đúng những tài nguyên sẽ được reset, chưa xóa gì.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/seminar/00-reset.ps1 -ProjectName url-shortener-replay -Prefix seminar-replay

# Chỉ áp dụng cho dữ liệu seminar có thể bỏ. Nhập RESET khi script yêu cầu.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/seminar/00-reset.ps1 -ProjectName url-shortener-replay -Prefix seminar-replay -Apply -DeleteData
```

Không thêm `-IncludeBaseImages` trước giờ thuyết trình; không cần `docker system
prune` hoặc `docker volume prune` để chạy kịch bản này.

## 3. Lệnh sử dụng trên sân khấu

Mở PowerShell tại thư mục gốc repository. Không cần khai báo hàm; dùng lệnh
ngắn theo số chương. Chỉ chạy một dòng ở đúng mốc cuối chương tương ứng:

```powershell
.\demo 1    # Sau trang 13
.\demo 2    # Sau trang 18
.\demo 3    # Sau trang 23
.\demo 4    # Trang Demo 24
```

Các tùy chọn thường dùng:

```powershell
.\demo -ListSteps        # Xem bản đồ chương
.\demo 1 -ListSteps      # Xem trước, chưa chạy demo
.\demo 1 -ShowDiff       # Hiện thêm diff source
.\demo 1 -NonInteractive # Tập thử không dừng chờ Enter
```

Mỗi phase hiện tag, commit và source thay đổi. Mỗi bước hiện mục tiêu, chờ Enter
rồi mới thực thi. Mã điều khiển chỉ hiện khi dùng `-ListSteps`. Lệnh thực tế
hiện ở dòng `PS>`, sau đó là `[OUTPUT]`,
`[EXIT N]` và các dòng `PASS`. Không cần gõ lại các lệnh Docker đã được script
thực hiện. `Q` dừng trước bước kế tiếp; lỗi bất ngờ dừng cả chương.

`-ListSteps` xem trước mà không checkout source hay chạy demo; `-NonInteractive`
bỏ các lần dừng để tập tự động. Trong lúc thuyết trình giữ chế độ có Enter để
khán giả đọc output. Không chuyển sang chương sau chỉ vì thấy một dòng `PASS`:
chờ thông báo `Chapter N complete` và kiểm tra lệnh đã thành công.

## 4. Kịch bản cuối chương 1 — sau trang 13

**Lời chuyển:** “Mình đã đi qua Dockerfile, image, container và port mapping.
Bây giờ nhóm gom các khái niệm đó vào một thí nghiệm trên chính backend.”

```powershell
.\demo 1
```

| Phase | Chỉ vào source/lệnh nào | Kết quả cần cho khán giả thấy | Câu chốt |
|---|---|---|---|
| 01 | Python trong `.venv-empty`, chạy `-m uvicorn` | `No module named uvicorn`, exit khác 0 nhưng được ghi nhận là lỗi **mong đợi** | Gửi source chưa mang theo dependency. |
| 02 | `docker pull`, `run`, `ps -a`, `logs`, `start`, `rm` | `Hello from a container`; tiến trình kết thúc thì container exited; xóa container vẫn còn image | Container có vòng đời riêng với image. |
| 03 | `backend/Dockerfile`, `.dockerignore`, `docker build`, `docker port` | Build thành công; backend được tạo; `docker port` không có mapping | `EXPOSE` mô tả cổng, chưa publish cổng ra host. |
| 04 | Lệnh `docker run` có `-p 127.0.0.1:18001:8000` | Mapping host → container; `/app/health` trả `200` | Browser gọi cổng host, Uvicorn vẫn nghe cổng 8000 trong container. |

Khi phase 03 hiện Dockerfile, dừng ở `COPY requirements`, cài dependency, `COPY
app`, `CMD`. Nêu vì sao copy dependency trước source hỗ trợ cache. Chỉ so sánh
thời gian build nếu đã đo; log `CACHED` là bằng chứng trực tiếp.

Địa chỉ kiểm tra nhanh sau chương: `http://localhost:18001/app/health`.
Chương này chỉ cần liveness; chưa khẳng định backend kết nối được database.
Không cần mở danh sách link ở giai đoạn này.

**Quay lại trang 14:** “Backend đã chạy và đã vào được từ host. Tiếp theo là
kết nối database và giữ dữ liệu khi container bị thay thế.”

## 5. Kịch bản cuối chương 2 — sau trang 18

Trình bày liên tục trang 14–18 trước. Ở trang 16, phân biệt ba hướng gọi:
browser → cổng publish trên host; container → service name trên cùng network;
container → dịch vụ host qua `host.docker.internal` trên Docker Desktop.

**Lời chuyển:** “Nhóm sẽ nối backend với PostgreSQL bằng tên container, rồi xóa
và tạo lại database hai lần: một lần bỏ dữ liệu, một lần giữ named volume.”

```powershell
.\demo 2
```

| Phase | Source/lệnh cần nhìn | Kết quả mong đợi |
|---|---|---|
| 05 | `docker/postgres/init.sql`, image digest, `docker run`, `pg_isready`, `\d urls` | PostgreSQL ready; bảng `urls` đã được tạo từ init SQL. |
| 06 | `docker network create/connect`, backend dùng `seminar-replay-pg:5432`, DNS lookup | Tên database phân giải được; HTTP smoke test CRUD, redirect, click và expiration đều `OK`. |
| 07, trước volume | SQL chèn marker, `docker rm -fv` database rồi tạo lại | `Disposable marker exists = 1`, sau đó `Disposable data lost = 0`. |
| 07, có named volume | `--mount type=volume`, thay container bằng `rm -f` và tạo lại | `Persistent marker survives replacement = 1`; smoke test vẫn `OK`. |
| 07, backup | `pg_dump` rồi `docker cp` | Có file `.seminar/backups/seminar-replay-backup.sql` độc lập với volume đang chạy và ngoài source worktree. |

Không đọc IP DNS như một giá trị cố định; IP có thể khác giữa các lần chạy.
Phân biệt cổng PostgreSQL nội bộ `5432` với cổng publish trên host `15433`.
Database PostgreSQL tự tạo anonymous volume nên thí nghiệm mất dữ liệu dùng
`rm -fv` để bỏ cả anonymous volume, không chỉ writable layer.

**Câu chốt:** “Named volume giúp dữ liệu sống qua việc thay container. Backup là
một bản sao riêng để phục hồi; dữ liệu xóa nhầm trong volume không tự quay lại.”
File SQL ở đây chứng minh export thành công; kịch bản này chưa thử restore backup.

**Quay lại trang 19:** “Các lệnh thủ công đúng nhưng dài. Compose sẽ ghi lại
network, volume và cấu hình đó trong một file.”

## 6. Kịch bản cuối chương 3 — sau trang 23

Nói hết trang 19–23: Compose, Redis, healthcheck rồi sơ đồ tổng thể. Khi nói cache
HIT vẫn có kiểm tra PostgreSQL và đếm click, tránh nói Redis loại bỏ toàn bộ query.

```powershell
.\demo 3
```

| Phase | Nội dung demo | Bằng chứng cần đọc |
|---|---|---|
| 08 | Dừng container thủ công; xem Compose, khởi động frontend/backend/postgres | Ba service chạy healthy; frontend và `/app/health` qua Nginx đều `200`; hai đường smoke test đều `OK`. |
| 09 | Source thêm Redis, `up --wait`, tạo URL, redirect MISS rồi HIT | Key mới chưa có; redirect `302`; click lần lượt `1`, `2`; `GET`, `TTL` và log Redis/cache được in. |
| 09 | Dừng Redis rồi gọi redirect | Vẫn `302`, click tăng; Redis được khởi động lại sau thí nghiệm. |
| 09 | Xóa URL; tạo link hết hạn ngắn | Cache bị xóa, link đã xóa trả `404`; link hết hạn trả `410`, click không tăng. |
| 10 | Inspect network/volume, smoke qua backend và Nginx, xem CI | `data` internal; có `pg_data`; integration test `OK`; file workflow được hiện khi có tại checkpoint. |

Khi source chuyển sang phase 08, mở `.seminar/source/compose.yaml`. Chỉ các phần
`services`, `networks`, `volumes`, `healthcheck`, `condition: service_healthy`.
Sau phase 09, chỉ dòng `REDIS_URL` và service Redis mới xuất hiện.

Các phase 08–10 cố ý đi từ ba lên bốn service, phù hợp nội dung chương. Ở phase
08 lịch sử, Compose chưa có Redis; overlay port riêng không thêm Redis vào đó.

**Câu chốt:** “Compose điều phối khởi động; Nginx là lối vào HTTP. PostgreSQL là
nguồn dữ liệu chính, Redis có thể mất mà ứng dụng vẫn xử lý được.”

**Quay lại trang 24:** “Hạ tầng đã được kiểm tra. Phần cuối sẽ đi một vòng bằng
giao diện, rồi chứng minh dữ liệu tồn tại sau khi tạo lại toàn bộ stack.”

## 7. Kịch bản chương 4 — trang Demo 24

```powershell
.\demo 4
```

Ở bước đầu phase 11, khi script in `Open http://localhost:18080 manually`, chuyển
sang trình duyệt. Script sẽ chờ Enter ở bước tiếp theo; chưa nhấn để có thời gian
demo UI:

1. Mở `http://localhost:18080`, tạo link `https://example.com` với shortcode chữ/số.
2. Copy short URL, mở ở tab khác để chứng minh redirect.
3. Quay về danh sách, Refresh để thấy click tăng; thử Expand/Go theo giao diện.
4. Quay terminal và nhấn Enter để tiếp tục các kiểm thử HTTP/cache.
5. Đến bước tạo link persistence, ghi nhận URL và click bằng `0`. Không tự mở link
   này trước khi script kiểm tra để tránh làm sai số đếm dự kiến.
6. Script chạy `compose down` **không có `-v`**, rồi `up` lại. Cho khán giả thấy
   PostgreSQL giữ row, Redis mất key; redirect đầu tiên trả `302`, click lên `1`,
   cache được tạo lại.

**Lời kết demo:** “Container đã được thay thế; dữ liệu trong named volume vẫn
còn. Image chứa ứng dụng, PostgreSQL lưu dữ liệu, Redis giữ cache có thể tái tạo.”

Slide 24 có website `https://urlshortener.zaabinh.id.vn/`. Có thể mở để giới thiệu
bản deploy, nhưng các thí nghiệm dừng Redis, xóa container và kiểm thử tự động
đều chạy local. Không dùng dữ liệu production làm marker demo.

`master` hiện tại có ownership theo browser và URL `/{public_code}` dùng mã công khai
tự chọn duy nhất trên toàn hệ thống, hoặc 8 ký tự ngẫu nhiên nếu để trống,
không hiện owner; đường dẫn `/u/{owner_id}/{code}` cũ vẫn hoạt động. Các tag
seminar lịch sử dùng `/{code}`. Đây là hai phiên bản source khác nhau. Khi
theo slide, dùng bản local replay; đừng thay URL trong output bằng link production.
Chức năng tự thêm `https://` và ownership của bản mới không phải tiêu chí kiểm
thử giao diện của checkpoint cũ.

## 8. Chương 5 — quay về trang 25–30

Không tiếp tục gõ lệnh. Trang 26 nêu ứng dụng thực tế; trang 27 chốt ưu/hạn chế;
trang 28 kết luận; trang 29 phân công; trang 30 hỏi đáp.

Có thể hỏi khán giả hai câu gắn với demo:

- “Xóa nhầm một row trong database đang dùng volume thì volume tự khôi phục được
  không?” — Không; cần backup/khả năng phục hồi phù hợp.
- “Backend gọi database container khác bằng `localhost` có đúng không?” — Không;
  dùng tên service/container trên cùng network. `host.docker.internal` là hướng
  container gọi dịch vụ trên host, không thay thế port mapping cho browser.

## 9. Xử lý khi demo gián đoạn

| Hiện tượng | Cách xử lý |
|---|---|
| `No module named uvicorn` ở phase 01 | Đây là lỗi dự kiến; script xác nhận rồi tiếp tục. Lỗi ở phase khác vẫn cần xem nguyên nhân. |
| Trùng tên container/network | Không chạy lại cả chương ngay. Xem tài nguyên cũ; reset đúng project/prefix rồi bắt đầu lại từ chương 1. |
| `Replay source has edits` | `git -C .seminar/source status`; lưu/commit/stash chỉnh sửa tại worktree đó trước khi đổi checkpoint. Không dùng reset cưỡng bức. |
| Thiếu tag | `git fetch origin --tags`, kiểm tra danh sách tag rồi chạy lại. |
| `Another replay is using this source` | Đợi phiên replay đang chạy kết thúc. Các project Docker khác nhau vẫn dùng chung source nếu chạy từ cùng controller. |
| Cổng đã có ứng dụng dùng | Chọn bộ cổng khác bằng `-HttpPort`, `-BackendPort`, `-DatabasePort`; truyền cùng bộ đó cho cả bốn chương và sửa địa chỉ browser tương ứng. |
| Lỗi smoke sau khi tự mở marker | Xem số đếm bị thay đổi ở bước nào; chạy lại phase từ bước tạo marker, không từ bước assert cuối. |

Để chạy riêng một phase khi đã biết trạng thái hiện tại:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/seminar/run.ps1 -Phase 9 -ListSteps
# Ví dụ phần DELETE/expiration tự tạo record: bắt đầu từ bước 5 khi stack đã chạy.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/seminar/run.ps1 -Phase 9 -FromStep 5
# Persistence cần tạo marker ở bước 3 trước khi thay container ở bước 4.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/seminar/run.ps1 -Phase 11 -FromStep 3
```

`FromStep` không phục hồi biến của lần chạy trước. Các chương phụ thuộc trạng
thái chương trước; không bắt đầu chương 2 trên máy chưa hoàn thành chương 1.
Nếu thiếu thời gian, chốt kết quả đã có rồi quay lại slide; không chạy bước có
thể xóa dữ liệu chỉ để cố bắt kịp kịch bản.

Sau buổi trình bày, dùng reset preview/apply ở phần chuẩn bị để dọn riêng tài
nguyên seminar. Source replay và Git tags vẫn được giữ để lần sau dùng lại.
