# Thiết lập extension OpenVSX cho Antigravity IDE v2.8.0

Hướng dẫn này kết nối một extension trên kho OpenVSX trong Antigravity IDE `v2.8.0` tới dịch vụ `local-ai@agent.service` đang chạy trên WSL2 tại `http://127.0.0.1:9931/v1`. Quy trình chỉ thay đổi cấu hình người dùng của extension và tệp `keybindings.json`, không sửa tệp cài đặt lõi của Antigravity IDE.

## Điều kiện tiên quyết

Đảm bảo máy trạm Windows 10 và WSL2 `Ubuntu` đã cài đặt xong dịch vụ `local-ai@agent.service` theo [profiles/agent.env](../../profiles/agent.env) và [systemd/local-ai@.service](../../systemd/local-ai@.service). Kiểm tra tệp khóa `/etc/local-ai/api.key` đã tồn tại bên trong `Ubuntu` và có độ dài tối thiểu 32 ký tự.

## Khởi động phiên suy luận cục bộ

Mở Windows PowerShell 5.1 tại thư mục gốc kho mã nguồn và bật `local-ai@agent.service` bằng [start-session.ps1](../../scripts/windows/start-session.ps1).

1. Chạy lệnh khởi động phiên tác nhân lập trình trên cổng `9931`.

```powershell
powershell -ExecutionPolicy Bypass -File scripts\windows\start-session.ps1 -Role agent -TimeoutSec 60
```

2. Xác nhận đầu ra hiển thị thông báo `OK: local-ai@agent.service healthy at http://127.0.0.1:9931/health` (hoặc `already healthy`) và mã thoát bằng `0`.

Nếu lệnh dừng với mã khác `0`, đối chiếu bảng mã thoát từ [start-session.ps1](../../scripts/windows/start-session.ps1) dưới đây trước khi mở IDE.

| Mã thoát | Nguyên nhân | Cách xử lý |
| :--- | :--- | :--- |
| `10` | Thiếu `/dev/dxg` hoặc VRAM trống dưới `9500` MiB | Đóng bớt ứng dụng dùng GPU trên Windows rồi chạy lại. |
| `11` | Cổng `9931` bị chiếm hoặc dịch vụ xung đột đang chạy | Kiểm tra `cloudflared.service` và `snap.ollama.listener.service` trong `Ubuntu`. |
| `12` | Sai định dạng hoặc dính ký tự `\r` trong tệp `.env` | Kiểm tra lại cấu hình `/etc/local-ai/agent.env`. |
| `13` | Quá `60` giây nhưng `/health` chưa trả về `200` | Xem nhật ký bằng `wsl.exe -d Ubuntu -u root -- journalctl -u local-ai@agent -n 50 --no-pager`. |
| `14` | Thiếu hoặc không đọc được tệp `.env`, model GGUF, hoặc `/etc/local-ai/api.key` | Chạy lại bước kiểm tra và triển khai dịch vụ trong WSL2 `Ubuntu`. |
| `1` | Lỗi khác từ `systemctl start` | Kiểm tra nhật ký `journalctl -u local-ai@agent`. |

Bạn có thể chạy thêm [smoke-test.ps1](../../scripts/windows/smoke-test.ps1) để kiểm chứng cổng loopback `127.0.0.1:9931`, xác thực Bearer `401`, mô hình `local-coder-agent`, và thời gian hủy luồng SSE dưới `500` ms.

```powershell
powershell -ExecutionPolicy Bypass -File scripts\windows\smoke-test.ps1 -Port 9931
```

## Cài đặt extension từ OpenVSX

Chọn một trong ba extension từ kho OpenVSX tích hợp sẵn trong Antigravity IDE `v2.8.0`. Không chỉnh sửa bất kỳ tệp nào trong thư mục cài đặt của Antigravity IDE.

- `Cline` (`saoudrizwan.claude-dev`, khuyến nghị)
- `Roo Code` (`RooVeterinaryInc.roo-cline`)
- `Kilo Code` (`kilocode.kilo-code`)

1. Mở Antigravity IDE `v2.8.0`.
2. Nhấn `Ctrl+Shift+X` để mở khung **Extensions**.
3. Nhập tên hoặc mã extension bạn chọn vào ô tìm kiếm, sau đó nhấn **Install**.
4. Nhấn **Reload Window** nếu extension yêu cầu sau khi cài đặt.

## Cấu hình nhà cung cấp OpenAI Compatible

Thiết lập cấu hình dưới đây trong phần cài đặt của `Cline` (thao tác tương tự với `Roo Code` và `Kilo Code`).

1. Mở thanh bên của `Cline` rồi nhấn biểu tượng bánh răng **Settings**.
2. Chọn `OpenAI Compatible` ở mục **API Provider**.
3. Điền các thông số khớp với [profiles/agent.env](../../profiles/agent.env) và [systemd/local-ai@.service](../../systemd/local-ai@.service).

| Trường cấu hình | Giá trị | Nguồn đối chiếu |
| :--- | :--- | :--- |
| **Base URL** | `http://127.0.0.1:9931/v1` | `LOCAL_AI_HOST=127.0.0.1`, `LOCAL_AI_PORT=9931` |
| **Model ID** | `local-coder-agent` | `LOCAL_AI_ALIAS=local-coder-agent` |
| **Context Window** | `32768` | `LOCAL_AI_CTX_SIZE=32768` |

Giữ nguyên địa chỉ IPv4 `127.0.0.1` và không thay bằng tên máy `localhost`. Trên Windows 10 dùng WSL2 NAT, tên `localhost` có thể phân giải sang địa chỉ IPv6 `::1` trước, trong khi `llama-server` chỉ lắng nghe trên IPv4 `127.0.0.1` và `wslrelay.exe` chuyển tiếp lưu lượng IPv4 loopback. Thay bằng `localhost` sẽ gây lỗi kết nối hoặc hết thời gian chờ.

Vì `local-ai@agent.service` chạy với tham số `-np 1`, dịch vụ chỉ xử lý một luồng yêu cầu tại một thời điểm. Không gửi song song nhiều tác vụ chat cùng lúc từ nhiều khung extension.

## Nạp API Key vào SecretStorage qua clipboard

Cảnh báo bảo mật trước khi thao tác. Không in nội dung `/etc/local-ai/api.key` ra màn hình terminal và không lưu khóa dưới dạng văn bản thuần vào bất kỳ tệp nào trong thư mục mã nguồn.

1. Chạy lệnh PowerShell 5.1 dưới đây để đọc khóa từ WSL2 `Ubuntu`, cắt ký tự trống cuối dòng, và chép thẳng vào clipboard Windows mà không in ra `stdout`.

```powershell
try { $k = ((wsl.exe -d Ubuntu -u root -- cat /etc/local-ai/api.key | Out-String) -replace '\x00', '').Trim(); if ($LASTEXITCODE -eq 0 -and $k.Length -ge 32) { Set-Clipboard -Value $k } } finally { Remove-Variable -Name k -ErrorAction SilentlyContinue }
```

2. Mở lại cài đặt của `Cline`, dán (`Ctrl+V`) khóa từ clipboard vào ô **API Key**, rồi lưu cấu hình để extension ghi khóa vào `SecretStorage` được mã hóa bởi Windows DPAPI.
3. Xóa ngay clipboard Windows sau khi dán bằng lệnh PowerShell 5.1 dưới đây.

```powershell
Set-Clipboard -Value $null
```

Nếu bạn dùng Command Prompt hoặc muốn ghi đè bằng dòng lệnh `cmd`, chạy lệnh thay thế sau.

```powershell
cmd /c "echo off | clip"
```

Tắt tính năng đồng bộ clipboard đám mây (Sync across devices) trong Windows Settings trước khi sao chép khóa. Nếu Windows đang bật lịch sử clipboard (`Win+V`), mở hộp thoại `Win+V` và xóa thủ công mục chứa khóa vừa dán.

## Áp dụng phím tắt không xung đột

Antigravity IDE tích hợp sẵn gói `google-antigravity` dùng các tổ hợp phím `Ctrl+L`, `Ctrl+Shift+L`, và `Alt+Enter`. Tệp mẫu [keybindings.sample.json](keybindings.sample.json) gỡ các ánh xạ xung đột của `Cline` trên ba tổ hợp phím đó và chuyển thao tác sang nhóm phím `Ctrl+Alt`.

| Phím mới | Lệnh Cline | Tác dụng | Phím được giải phóng |
| :--- | :--- | :--- | :--- |
| `Ctrl+Alt+L` | `claude-dev.SidebarProvider.focus` | Mở và đưa con trỏ vào khung chat của Cline | `Ctrl+L` |
| `Ctrl+Alt+Shift+L` | `cline.plusButtonClicked` | Tạo tác vụ chat mới | `Ctrl+Shift+L` |
| `Ctrl+Alt+Enter` | `cline.addToChat` | Gửi đoạn mã đang chọn (`editorHasSelection`) vào chat | `Alt+Enter` |

Giữ nguyên phím `Tab` không gán cho lệnh chat hoặc agent nào trong extension OpenVSX. Phím `Tab` được dành sẵn cho tính năng hoàn thành mã nội dòng FIM ở lộ trình v1.1 cùng cấu hình [profiles/fim.env.example](../../profiles/fim.env.example) trên cổng `9932`.

1. Mở Command Palette trong Antigravity IDE `v2.8.0` bằng `Ctrl+Shift+P`.
2. Chọn lệnh **Preferences: Open Keyboard Shortcuts (JSON)** để mở tệp `keybindings.json` cá nhân của bạn.
3. Sao chép các phần tử JSON từ [keybindings.sample.json](keybindings.sample.json) vào bên trong cặp dấu ngoặc vuông `[ ]` của tệp `keybindings.json`. Nếu tệp của bạn đã có cấu hình khác, chỉ chép các đối tượng `{ ... }` bên trong mảng và đảm bảo giữa hai phần tử liền kề có đúng một dấu phẩy.
4. Lưu tệp `keybindings.json` (`Ctrl+S`).

Nếu bạn cài đặt `Roo Code` hoặc `Kilo Code` thay cho `Cline`, mở **Preferences: Open Keyboard Shortcuts** (`Ctrl+K Ctrl+S`), tìm theo tên extension đó, và kiểm tra không có lệnh nào gắn vào `Ctrl+L`, `Ctrl+Shift+L`, `Alt+Enter`, hoặc `Tab`.

## Kiểm tra nhanh sau thiết lập

Thực hiện lần lượt bốn bước kiểm tra sau để xác nhận extension giao tiếp đúng với `local-ai@agent.service` trước khi bắt đầu công việc chính.

- Xác nhận tên `local-coder-agent` xuất hiện hoặc phản hồi khi bạn gửi một câu hỏi ngắn trong extension mà không gặp lỗi `401` hay lỗi kết nối.
- Thử nghiệm tác vụ đọc và sửa hai tệp trong một thư mục tạm tách biệt, sau đó kiểm tra extension gọi tool JSON và áp dụng bản vá hợp lệ lên cả hai tệp.
- Gửi một yêu cầu sinh văn bản dài, nhấn nút **Cancel** hoặc **Stop** trong khung chat khi luồng trả lời đang chạy, và xác nhận việc sinh mã dừng ngay.
- Chạy `Get-NetTCPConnection -LocalPort 9931` trong PowerShell khi dịch vụ đang chạy để xác nhận mọi kết nối chỉ nằm trên `127.0.0.1`.

Khi kết thúc phiên làm việc, chạy [stop-session.ps1](../../scripts/windows/stop-session.ps1) để dừng `local-ai@agent.service` và giải phóng toàn bộ VRAM trên GPU.

```powershell
powershell -ExecutionPolicy Bypass -File scripts\windows\stop-session.ps1 -Role agent
```

Để tích hợp với CLI, script, hoặc SDK ngoài Antigravity IDE, xem đặc tả HTTP API tại [client-contract.md](../generic-openai/client-contract.md).
