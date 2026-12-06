# Đặc tả hợp đồng HTTP API chuẩn OpenAI

Tài liệu này mô tả hợp đồng HTTP API tại `http://127.0.0.1:9931` do tiến trình `llama-server` thuộc dịch vụ `local-ai@agent.service` cung cấp trong WSL2 Ubuntu. Các công cụ dòng lệnh, SDK ngôn ngữ lập trình và trình soạn thảo cục bộ tích hợp trực tiếp qua hợp đồng này mà không phụ thuộc vào phần mở rộng của riêng một IDE nào.

## Thông số kết nối và chính sách dịch vụ

| Tham số | Giá trị cố định | Nguồn cấu hình và cờ thực thi |
| :--- | :--- | :--- |
| Base URL gốc | `http://127.0.0.1:9931` | `LOCAL_AI_HOST=127.0.0.1` và `LOCAL_AI_PORT=9931` trong [profiles/agent.env](../../profiles/agent.env) |
| Base URL cho SDK OpenAI | `http://127.0.0.1:9931/v1` | Tiền tố chuẩn cho các thư viện tự ghép đường dẫn `/models`, `/chat/completions` và `/completions` |
| Phiên bản máy chủ | `llama.cpp` `b12864` | Nhị phân `/opt/local-ai/current/llama-server` trong [manifest/runtime.lock.json](../../manifest/runtime.lock.json) |
| Chính sách CORS | `--cors-origins localhost` | `LOCAL_AI_CORS_ORIGINS=localhost`, chỉ cho phép yêu cầu cùng nguồn gốc |
| Giao diện web tích hợp | Đã tắt (`--no-webui`) | Khai báo trong [systemd/local-ai@.service](../../systemd/local-ai@.service) |
| Số slot xử lý đồng thời | `1` (`-np 1`) | `LOCAL_AI_PARALLEL=1`, phục vụ tuần tự trên slot `0` |
| Kích thước ngữ cảnh | `32768` token (`-c 32768`) | `LOCAL_AI_CTX_SIZE=32768` |
| Thời gian chờ đọc và ghi | `300` giây (`--timeout 300`) | Khai báo trong [systemd/local-ai@.service](../../systemd/local-ai@.service) |
| Vòng đời dịch vụ | Theo phiên (`On-Demand`) | Bật qua [scripts/windows/start-session.ps1](../../scripts/windows/start-session.ps1), tắt qua [scripts/windows/stop-session.ps1](../../scripts/windows/stop-session.ps1) |

### Quy tắc địa chỉ IPv4 loopback

Mọi máy khách trên Windows và WSL2 bắt buộc kết nối bằng địa chỉ số `127.0.0.1`, không dùng tên máy `localhost`. Trên Windows 10 chạy WSL2 ở chế độ NAT, tiến trình `wslrelay.exe` chỉ mở cổng lắng nghe trên giao diện IPv4 `127.0.0.1` và không mở trên IPv6 `::1`. Nếu máy khách phân giải tên `localhost` sang `::1`, kết nối TCP sẽ bị từ chối.

Ở phía máy chủ, [scripts/wsl/preflight.sh](../../scripts/wsl/preflight.sh) từ chối khởi động với mã thoát `11` nếu `LOCAL_AI_HOST` khác `127.0.0.1` hoặc cổng `9931` đã bị chiếm. Ở phía Windows, [scripts/windows/smoke-test.ps1](../../scripts/windows/smoke-test.ps1) thoát mã `11` nếu phát hiện socket đang lắng nghe trên địa chỉ khác `127.0.0.1`.

### Chính sách CORS và tắt giao diện web

Đơn vị [systemd/local-ai@.service](../../systemd/local-ai@.service) bật cờ `--cors-origins localhost` và `--no-webui`. Cờ `--no-webui` tắt giao diện Llama Chat tích hợp sẵn. Cờ `--cors-origins localhost` giới hạn CORS theo chính sách cùng nguồn gốc, nên máy chủ không cấp header `Access-Control-Allow-Origin` cho các nguồn gốc lạ từ trình duyệt.

### Vòng đời theo phiên

Dịch vụ `local-ai@agent.service` ở trạng thái tắt mặc định (`disabled` trong `systemd`) để trả lại toàn bộ VRAM khi không lập trình. Chạy [scripts/windows/start-session.ps1](../../scripts/windows/start-session.ps1) trước khi gửi yêu cầu suy luận. Kịch bản này khởi động dịch vụ và thăm dò `GET /health` mỗi `500 ms` (hạn mức chờ `2` giây cho mỗi lần thăm dò, tổng thời gian chờ mặc định `60` giây, trả mã thoát `13` nếu quá hạn). Khi kết thúc phiên, chạy [scripts/windows/stop-session.ps1](../../scripts/windows/stop-session.ps1) để dừng dịch vụ và xác nhận thu hồi VRAM.

Hồ sơ [profiles/fim.env.example](../../profiles/fim.env.example) giữ chỗ tham số cho vai trò dự phòng `fim` trên cổng `9932` ở phiên bản tương lai. Phiên bản hiện tại chỉ phục vụ vai trò `agent` trên `127.0.0.1:9931`.

## Xác thực Bearer và quản lý khóa

Tất cả endpoint nghiệp vụ và endpoint giám sát slot đều yêu cầu header HTTP `Authorization: Bearer <key>`.

- **Nguồn sinh khóa.** Kịch bản [scripts/wsl/deploy-service.sh](../../scripts/wsl/deploy-service.sh) tạo tệp `/etc/local-ai/api.key` một lần duy nhất nếu tệp chưa tồn tại hoặc ngắn hơn `32` ký tự. Khóa gồm `32` byte ngẫu nhiên từ `/dev/urandom` (`head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n'`), tạo thành chuỗi hex `64` ký tự tương ứng `256` bit entropy. Những lần chạy lại `deploy-service.sh` sau đó giữ nguyên khóa đang có.
- **Phân quyền Linux.** Thư mục `/etc/local-ai/` có quyền `0750` thuộc `root:local-ai`. Tệp `/etc/local-ai/api.key` có quyền `0640` thuộc `root:local-ai`.
- **Nạp khóa vào máy chủ.** Tệp đơn vị [systemd/local-ai@.service](../../systemd/local-ai@.service) truyền khóa bằng cờ `--api-key-file /etc/local-ai/api.key` (`LOCAL_AI_API_KEY_FILE`), không truyền giá trị khóa qua cờ dòng lệnh `--api-key` để tránh lộ khóa trên danh sách tiến trình.
- **Quy tắc bảo vệ ở máy khách.** Đọc khóa từ `/etc/local-ai/api.key` trực tiếp vào biến trong bộ nhớ và cắt bỏ ký tự xuống dòng hoặc byte NUL dư thừa. Tuyệt đối không ghi cứng khóa vào tệp cấu hình trong kho mã Git, không lưu khóa ra tệp tạm trên đĩa và không in khóa hay header `Authorization` ra màn hình hoặc nhật ký.

## Định danh model bất biến

Mọi máy khách bắt buộc gửi giá trị `"model": "local-coder-agent"` trong nội dung yêu cầu. Cờ `--alias local-coder-agent` trong [systemd/local-ai@.service](../../systemd/local-ai@.service) (đọc từ `LOCAL_AI_ALIAS=local-coder-agent` trong [profiles/agent.env](../../profiles/agent.env)) ánh xạ định danh này vào trọng số đang kích hoạt tại `/var/lib/local-ai/models/active-agent.gguf`.

Liên kết tượng trưng `active-agent.gguf` trỏ tới tệp GGUF đã kiểm tra mã băm SHA-256 trong [manifest/models.lock.json](../../manifest/models.lock.json). Cơ chế tách biệt này cho phép thay đổi tệp GGUF bên dưới mà không phải cập nhật cấu hình ở bất kỳ máy khách nào.

## Danh mục endpoint HTTP

| Phương thức và đường dẫn | Header yêu cầu | Phản hồi thành công | Mã lỗi có thể gặp |
| :--- | :--- | :--- | :--- |
| `GET /health` | Không yêu cầu | `200 OK`, JSON `{"status":"ok"}` | `503` |
| `GET /v1/models` | `Authorization: Bearer <key>` | `200 OK`, JSON liệt kê model `"id": "local-coder-agent"` | `401` |
| `POST /v1/chat/completions` | `Authorization: Bearer <key>`, `Content-Type: application/json` | `200 OK`, JSON hoặc SSE `text/event-stream` | `400`, `401`, `503` |
| `POST /v1/completions` | `Authorization: Bearer <key>`, `Content-Type: application/json` | `200 OK`, JSON hoặc SSE `text/event-stream` | `400`, `401`, `503` |
| `GET /slots` | `Authorization: Bearer <key>` | `200 OK`, mảng JSON trạng thái slot (`id` và `is_processing`) | `401` |

### `GET /health`

Endpoint kiểm tra trạng thái sẵn sàng này không yêu cầu xác thực Bearer. Khi `llama-server` đang nạp trọng số GGUF vào VRAM, máy chủ trả về `503 Service Unavailable`. Khi nạp xong và sẵn sàng suy luận, máy chủ trả về `200 OK` với thân JSON `{"status":"ok"}`. Kịch bản [scripts/windows/start-session.ps1](../../scripts/windows/start-session.ps1) dùng endpoint này để chờ dịch vụ sẵn sàng.

### `GET /v1/models`

Endpoint trả về danh sách các model đang phục vụ dưới dạng đối tượng JSON có mảng `data`, trong đó phần tử hoạt động mang trường `"id": "local-coder-agent"`. Máy chủ trả về `401 Unauthorized` nếu thiếu header `Authorization: Bearer <key>` hoặc sai giá trị khóa.

### `POST /v1/chat/completions`

Endpoint suy luận hội thoại và gọi công cụ chuẩn OpenAI với `"model": "local-coder-agent"` và mảng `"messages"`.

- **Chế độ không stream.** Khi `"stream"` bằng `false` hoặc không khai báo, máy chủ trả về `200 OK` với `Content-Type: application/json` chứa đối tượng kết quả tại `choices[0].message`.
- **Chế độ stream SSE.** Khi `"stream": true`, máy chủ trả về `200 OK` với `Content-Type: text/event-stream`. Mỗi sự kiện là một dòng bắt đầu bằng `data: ` chứa JSON `choices[0].delta`, kết thúc bằng dòng `data: [DONE]`. Truyền thêm `"stream_options": {"include_usage": true}` nếu máy khách cần thống kê token `usage` ở cuối luồng.
- **Hỗ trợ gọi công cụ.** Phiên bản `llama-server` `b12864` bật sẵn engine template `--jinja` theo mặc định, hỗ trợ đầy đủ hai tham số `tools` và `tool_choice`.
- **Trường suy luận `reasoning_content`.** Cờ `--reasoning-format` trên `llama-server` `b12864` mặc định là `auto`. Khi model sinh chuỗi suy luận, máy chủ tách phần suy luận vào trường `choices[0].message.reasoning_content` ở chế độ không stream hoặc `choices[0].delta.reasoning_content` trong từng chunk SSE, giữ trường `content` và đối số `tool_calls` tách biệt sạch sẽ.

### `POST /v1/completions`

Endpoint sinh văn bản thô từ chuỗi `"prompt"` kèm `"model": "local-coder-agent"`, phù hợp cho các công cụ CLI hoặc kịch bản tự động cục bộ không dùng cấu trúc hội thoại `messages`. Endpoint hỗ trợ cả chế độ JSON một lần (`"stream": false`, đọc văn bản tại `choices[0].text`) và chế độ SSE (`"stream": true`).

### `GET /slots`

Endpoint giám sát slot xử lý được bật mặc định trên `llama-server` `b12864` và yêu cầu header `Authorization: Bearer <key>` khi dịch vụ chạy kèm `--api-key-file`. Phản hồi `200 OK` là một mảng JSON. Do dịch vụ cấu hình `-np 1`, mảng chứa một slot với `"id": 0` và trường boolean `"is_processing"`. Kịch bản [scripts/windows/smoke-test.ps1](../../scripts/windows/smoke-test.ps1) thăm dò endpoint này để kiểm tra slot `0` đã rảnh (`"is_processing": false`) sau khi hủy luồng SSE.

## Mã lỗi HTTP và giới hạn tham số trên `llama-server` `b12864`

| Mã HTTP | Nguyên nhân và điều kiện kích hoạt |
| :--- | :--- |
| `400 Bad Request` | JSON đầu vào sai cú pháp, thiếu trường bắt buộc (`messages` hoặc `prompt`), hoặc truyền tổ hợp tham số không được `llama-server` `b12864` hỗ trợ |
| `401 Unauthorized` | Thiếu header `Authorization: Bearer <key>` hoặc giá trị khóa không khớp `/etc/local-ai/api.key` |
| `403 Forbidden` hoặc chặn CORS | Yêu cầu mang header `Origin` không thuộc chính sách `--cors-origins localhost` |
| `503 Service Unavailable` | `GET /health` được gọi trong lúc đang nạp model vào VRAM, hoặc slot `0` (`-np 1`) bận vượt quá thời gian chờ `--timeout 300` (`300` giây) |

Trên `llama-server` `b12864`, máy chủ từ chối với mã `400 Bad Request` trong hai trường hợp kết hợp tham số ở `POST /v1/chat/completions`:

- Truyền `tools` (khác `"none"`) đồng thời với `response_format` hoặc `json_schema`.
- Truyền `tools` đồng thời với `"stream": true` và `logprobs`.

Khi một yêu cầu gửi từ trình duyệt hoặc công cụ kiểm tra nguồn gốc mang header `Origin` bên ngoài (ví dụ `https://evil.example`), máy chủ không trả về header `Access-Control-Allow-Origin` cho nguồn đó và có thể trả về `403 Forbidden`, ngăn chặn truy cập chéo nguồn. Các máy khách dòng lệnh hoặc tiến trình chạy trực tiếp trên máy chủ không gửi header `Origin` chéo nguồn sẽ không gặp giới hạn này.

## Hợp đồng hủy luồng SSE và giải phóng slot

Vì dịch vụ chỉ chạy một slot (`-np 1`), mọi yêu cầu mới đều chờ nếu slot `0` đang sinh token. Khi máy khách đóng hoặc hủy kết nối TCP đang đọc luồng SSE, `wslrelay.exe` chuyển tín hiệu ngắt kết nối tới `llama-server` để dừng vòng lặp giải mã ngay lập tức và trả slot `0` về trạng thái `"is_processing": false`.

Thời gian từ lúc máy khách hủy kết nối TCP tới lúc slot `0` trở về rảnh phải nhỏ hơn `500 ms`. Phép kiểm chứng tại cổng `G4` bằng [scripts/windows/smoke-test.ps1](../../scripts/windows/smoke-test.ps1) đo được `156 ms` và `146 ms`.

Trên Windows PowerShell 5.1 (.NET Framework 4.8), lệnh `Invoke-RestMethod` luôn đợi toàn bộ phản hồi trước khi trả kết quả, còn lớp `System.Net.Http.HttpClient` có thể bị trễ do chờ xả phần thân luồng khi gọi `Dispose`. Để cắt ngay kết nối TCP khi hủy luồng SSE trên PowerShell 5.1, sử dụng `[System.Net.HttpWebRequest]` và gọi `$req.Abort()` thông qua `CancellationTokenSource` như cách cài đặt trong [scripts/windows/smoke-test.ps1](../../scripts/windows/smoke-test.ps1).

## Ví dụ gọi API từ PowerShell 5.1 và WSL `curl`

### Ví dụ trên Windows PowerShell 5.1 (`Invoke-RestMethod`)

Đoạn lệnh dưới đây đọc `/etc/local-ai/api.key` trực tiếp vào biến bộ nhớ qua `wsl.exe`, không lưu khóa xuống đĩa và không in khóa ra màn hình. Trên Windows PowerShell 5.1, thân JSON phải chuyển sang mảng byte UTF-8 bằng `[System.Text.Encoding]::UTF8.GetBytes` kèm `-ContentType 'application/json; charset=utf-8'` để giữ nguyên ký tự Unicode khi gửi. Chuỗi mẫu trong đoạn lệnh dùng ký tự ASCII thuần để không bị lệch bảng mã nếu lưu thành tệp `.ps1` không có UTF-8 BOM.

```powershell
$ErrorActionPreference = 'Stop'

# Nap khoa vao bo nho tu WSL2, khong in ra man hinh va khong ghi ra dia
$rawKey = & wsl.exe -d Ubuntu -u root -- cat /etc/local-ai/api.key 2>$null
if ($LASTEXITCODE -ne 0 -or -not $rawKey) {
	throw 'Khong doc duoc /etc/local-ai/api.key qua wsl.exe'
}
$apiKey = (($rawKey | Out-String) -replace '\x00', '').Trim()
if ($apiKey.Length -lt 32) {
	throw 'Khoa API ngan hon 32 ky tu'
}
$headers = @{ Authorization = "Bearer $apiKey" }

try {
	# 1. GET /health (khong can Bearer)
	$health = Invoke-RestMethod -Method Get -Uri 'http://127.0.0.1:9931/health'
	$health | ConvertTo-Json -Compress

	# 2. GET /v1/models
	$models = Invoke-RestMethod -Method Get -Uri 'http://127.0.0.1:9931/v1/models' -Headers $headers
	$models.data | Select-Object -ExpandProperty id

	# 3. POST /v1/chat/completions (khong stream, gui mang byte UTF-8)
	$chatPayload = @{
		model = 'local-coder-agent'
		temperature = 0.1
		max_tokens = 128
		stream = $false
		messages = @(
			@{ role = 'user'; content = 'Write a Python function to check if n is prime.' }
		)
	} | ConvertTo-Json -Depth 5 -Compress
	$chatBytes = [System.Text.Encoding]::UTF8.GetBytes($chatPayload)
	$chatResp = Invoke-RestMethod -Method Post `
		-Uri 'http://127.0.0.1:9931/v1/chat/completions' `
		-Headers $headers `
		-ContentType 'application/json; charset=utf-8' `
		-Body $chatBytes
	$chatResp.choices[0].message.content

	# 4. POST /v1/completions (van ban tho)
	$compPayload = @{
		model = 'local-coder-agent'
		prompt = 'def is_prime(n: int) -> bool:'
		temperature = 0.1
		max_tokens = 64
		stream = $false
	} | ConvertTo-Json -Depth 3 -Compress
	$compBytes = [System.Text.Encoding]::UTF8.GetBytes($compPayload)
	$compResp = Invoke-RestMethod -Method Post `
		-Uri 'http://127.0.0.1:9931/v1/completions' `
		-Headers $headers `
		-ContentType 'application/json; charset=utf-8' `
		-Body $compBytes
	$compResp.choices[0].text

	# 5. GET /slots (kiem tra slot 0)
	$slots = Invoke-RestMethod -Method Get -Uri 'http://127.0.0.1:9931/slots' -Headers $headers
	$slots | Select-Object id, is_processing
}
finally {
	Remove-Variable -Name rawKey, apiKey, headers -ErrorAction SilentlyContinue
}
```

### Ví dụ trên WSL2 Ubuntu (`curl` trong `bash`)

Do `/etc/local-ai/api.key` mang quyền `0640 root:local-ai`, người dùng thường trong WSL2 dùng `sudo cat /etc/local-ai/api.key` (hoặc `cat` trực tiếp nếu tài khoản thuộc nhóm `local-ai`). Tham số `--config <(printf ...)` truyền header xác thực qua ống dẫn ẩn danh trong bộ nhớ để tránh ghi đĩa và tránh lộ khóa trên danh sách đối số tiến trình.

```bash
# Chay trong bash cua WSL2 Ubuntu
api_key="$(sudo cat /etc/local-ai/api.key | tr -d '\r\n')"
if [[ "${#api_key}" -lt 32 ]]; then
	unset api_key
	printf 'ERROR: /etc/local-ai/api.key khong hop le\n' >&2
	return 1 2>/dev/null || exit 1
fi

# 1. GET /health (khong can Bearer)
curl -sS --fail-with-body http://127.0.0.1:9931/health
printf '\n'

# 2. GET /v1/models
curl -sS --fail-with-body \
	--config <(printf 'header = "Authorization: Bearer %s"\n' "$api_key") \
	http://127.0.0.1:9931/v1/models
printf '\n'

# 3. POST /v1/chat/completions (khong stream)
curl -sS --fail-with-body \
	-H "Content-Type: application/json" \
	--config <(printf 'header = "Authorization: Bearer %s"\n' "$api_key") \
	-d '{"model":"local-coder-agent","temperature":0.1,"max_tokens":128,"stream":false,"messages":[{"role":"user","content":"Write a Python function to check if n is prime."}]}' \
	http://127.0.0.1:9931/v1/chat/completions
printf '\n'

# 4. POST /v1/chat/completions (SSE stream)
curl -sS -N --fail-with-body \
	-H "Content-Type: application/json" \
	-H "Accept: text/event-stream" \
	--config <(printf 'header = "Authorization: Bearer %s"\n' "$api_key") \
	-d '{"model":"local-coder-agent","temperature":0.1,"max_tokens":128,"stream":true,"messages":[{"role":"user","content":"Count from 1 to 5."}]}' \
	http://127.0.0.1:9931/v1/chat/completions
printf '\n'

# 5. POST /v1/completions (van ban tho)
curl -sS --fail-with-body \
	-H "Content-Type: application/json" \
	--config <(printf 'header = "Authorization: Bearer %s"\n' "$api_key") \
	-d '{"model":"local-coder-agent","prompt":"def is_prime(n: int) -> bool:","temperature":0.1,"max_tokens":64,"stream":false}' \
	http://127.0.0.1:9931/v1/completions
printf '\n'

# 6. GET /slots
curl -sS --fail-with-body \
	--config <(printf 'header = "Authorization: Bearer %s"\n' "$api_key") \
	http://127.0.0.1:9931/slots
printf '\n'

unset api_key
```

## Tệp tham chiếu trong kho mã

| Tệp trong kho mã | Vai trò đối với hợp đồng API |
| :--- | :--- |
| [profiles/agent.env](../../profiles/agent.env) | Định nghĩa cổng `9931`, địa chỉ `127.0.0.1`, alias `local-coder-agent`, ngữ cảnh `32768`, `-np 1` và chính sách CORS |
| [profiles/fim.env.example](../../profiles/fim.env.example) | Hồ sơ mẫu dự phòng cho vai trò `fim` trên cổng `9932` ở v1.1 |
| [systemd/local-ai@.service](../../systemd/local-ai@.service) | Định nghĩa các cờ khởi chạy `llama-server`, `--api-key-file`, `--timeout 300`, `--no-webui` và sandbox tiến trình |
| [manifest/runtime.lock.json](../../manifest/runtime.lock.json) | Khóa phiên bản `llama.cpp` `b12864` và đường dẫn nhị phân `/opt/local-ai/current` |
| [manifest/models.lock.json](../../manifest/models.lock.json) | Danh mục các tệp GGUF hợp lệ được liên kết qua `active-agent.gguf` |
| [scripts/wsl/deploy-service.sh](../../scripts/wsl/deploy-service.sh) | Sinh và phân quyền `/etc/local-ai/api.key` (`0640 root:local-ai`) cùng `/etc/local-ai/agent.env` |
| [scripts/wsl/preflight.sh](../../scripts/wsl/preflight.sh) | Kiểm tra bắt buộc `LOCAL_AI_HOST=127.0.0.1`, `LOCAL_AI_CORS_ORIGINS=localhost` và tính hợp lệ của `api.key` trước khi chạy |
| [scripts/windows/start-session.ps1](../../scripts/windows/start-session.ps1) | Khởi động dịch vụ và thăm dò `GET /health` trả về `200 OK` |
| [scripts/windows/stop-session.ps1](../../scripts/windows/stop-session.ps1) | Dừng dịch vụ `local-ai@agent.service` và xác nhận thu hồi VRAM |
| [scripts/windows/smoke-test.ps1](../../scripts/windows/smoke-test.ps1) | Kiểm chứng tự động loopback `127.0.0.1:9931`, auth `401` và `200`, hủy luồng SSE qua `HttpWebRequest.Abort()` và `/slots` |
