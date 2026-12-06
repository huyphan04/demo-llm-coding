# Hướng dẫn vận hành Local AI trên WSL2

Kho mã này triển khai máy chủ `llama.cpp` `b12864` dùng CUDA 13.5 trong WSL2 Ubuntu trên GPU NVIDIA GeForce RTX 3060 12GB. Dịch vụ `local-ai@agent.service` phục vụ model `local-coder-agent` từ tệp `Qwen3.5-9B-Q6_K.gguf` với ngữ cảnh `32768` token tại địa chỉ `http://127.0.0.1:9931/v1`.

Dịch vụ chỉ lắng nghe trên `127.0.0.1` và yêu cầu Bearer token từ `/etc/local-ai/api.key`. Trong chế độ On-Demand, `systemd` giữ dịch vụ ở trạng thái `disabled` để bạn bật và tắt theo từng phiên từ Windows PowerShell.

## Cài đặt ban đầu

Thực hiện tuần tự năm bước sau từ Windows PowerShell tại thư mục gốc của kho mã.

1. Kiểm tra và chuẩn hóa tệp `.wslconfig` bằng [update-wslconfig.ps1](scripts/windows/update-wslconfig.ps1). Lệnh `-CheckOnly` thoát mã `0` nếu tệp đã đạt chuẩn hoặc mã `11` nếu cần sửa.

   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts/windows/update-wslconfig.ps1 -CheckOnly
   ```

   Nếu lệnh kiểm tra thoát mã `11`, chạy `-Apply` để xóa hai khóa cấm `networkingMode` và `firewall` rồi đặt `instanceIdleTimeout=-1`, `vmIdleTimeout=-1` và `localhostForwarding=true`. Sau khi áp dụng, tắt WSL2 và chờ `10` giây trước khi mở lại Ubuntu.

   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts/windows/update-wslconfig.ps1 -Apply
   wsl.exe --shutdown
   Start-Sleep -Seconds 10
   ```

2. Vệ sinh các dịch vụ nền trong WSL2 Ubuntu bằng [sanitize-wsl.sh](scripts/wsl/sanitize-wsl.sh). Lệnh `--apply` cần quyền `root` và lưu bản chụp trạng thái ban đầu vào `/var/backups/local-ai/wsl-services-state.json`. Script dừng và `mask` `snap.ollama.listener.service`, rồi dừng và `disable` `cloudflared.service`, `ssh.socket` và `ssh.service`. Chạy tiếp `--check` để xác nhận thoát mã `0`.

   ```powershell
   wsl.exe -d Ubuntu -u root -- bash /mnt/f/huy/demo-llm-coding/scripts/wsl/sanitize-wsl.sh --apply
   wsl.exe -d Ubuntu -u root -- bash /mnt/f/huy/demo-llm-coding/scripts/wsl/sanitize-wsl.sh --check
   ```

3. Cài đặt gói runtime `llama.cpp` `b12864` và `cudart` vào `/opt/local-ai/releases/b12864` bằng [install-runtime.sh](scripts/wsl/install-runtime.sh). Script đối chiếu kích thước và mã SHA-256 theo [runtime.lock.json](manifest/runtime.lock.json), kiểm tra thư viện động bằng `ldd`, và trỏ symlink `/opt/local-ai/current`.

   ```powershell
   wsl.exe -d Ubuntu -u root -- bash /mnt/f/huy/demo-llm-coding/scripts/wsl/install-runtime.sh --manifest /mnt/f/huy/demo-llm-coding/manifest/runtime.lock.json
   ```

4. Tải trọng số `qwen3.5-9b-q6_k` vào `/var/lib/local-ai/models/Qwen3.5-9B-Q6_K.gguf` và gắn symlink `/var/lib/local-ai/models/active-agent.gguf` bằng [fetch-model.sh](scripts/wsl/fetch-model.sh). Script kiểm tra giấy phép trong [models.lock.json](manifest/models.lock.json), kiểm tra dung lượng đĩa trống vượt mức tải cộng `10` GiB, và xác minh SHA-256.

   ```powershell
   wsl.exe -d Ubuntu -u root -- bash /mnt/f/huy/demo-llm-coding/scripts/wsl/fetch-model.sh --manifest /mnt/f/huy/demo-llm-coding/manifest/models.lock.json --model-id qwen3.5-9b-q6_k --activate-role agent
   ```

5. Triển khai dịch vụ `systemd` cho vai trò `agent` bằng [deploy-service.sh](scripts/wsl/deploy-service.sh). Script tạo tài khoản hệ thống `local-ai` và sinh `/etc/local-ai/api.key` nếu chưa có khóa từ `32` ký tự trở lên. Sau đó, script cài đặt [preflight.sh](scripts/wsl/preflight.sh), [agent.env](profiles/agent.env) và [local-ai@.service](systemd/local-ai@.service), rồi chạy `systemctl daemon-reload`.

   ```powershell
   wsl.exe -d Ubuntu -u root -- bash /mnt/f/huy/demo-llm-coding/scripts/wsl/deploy-service.sh --role agent --profile /mnt/f/huy/demo-llm-coding/profiles/agent.env
   ```

## Bắt đầu và kết thúc phiên hằng ngày

Dùng bốn thao tác PowerShell sau để bật dịch vụ, kiểm tra hoạt động, tắt dịch vụ và xem nhật ký.

### Khởi động phiên

Chạy [start-session.ps1](scripts/windows/start-session.ps1) để bật `local-ai@agent.service` và chờ `http://127.0.0.1:9931/health` trả về HTTP `200` trong tối đa `60` giây.

```powershell
powershell -ExecutionPolicy Bypass -File scripts/windows/start-session.ps1 -Role agent -TimeoutSec 60
```

Nếu không truyền tham số, script mặc định dùng `-Role agent` và `-TimeoutSec 60`, tự động ánh xạ vai trò `agent` sang cổng `9931`.

### Kiểm tra sau khi khởi động

Chạy [smoke-test.ps1](scripts/windows/smoke-test.ps1) để kiểm tra bốn điều kiện vận hành. Script xác minh socket chỉ mở trên `127.0.0.1:9931` và API từ chối khóa sai bằng mã `401`. Tiếp theo, script kiểm tra `local-coder-agent` trả lời hợp lệ và slot `0` được giải phóng dưới `500` ms sau khi hủy luồng SSE.

```powershell
powershell -ExecutionPolicy Bypass -File scripts/windows/smoke-test.ps1 -Port 9931
```

### Dừng phiên và giải phóng VRAM

Chạy [stop-session.ps1](scripts/windows/stop-session.ps1) khi kết thúc phiên làm việc để dừng `local-ai@agent.service`. Script chờ tối đa `10` giây cho `llama-server` thoát hoàn toàn rồi in lượng VRAM đã giải phóng.

```powershell
powershell -ExecutionPolicy Bypass -File scripts/windows/stop-session.ps1 -Role agent
```

### Xem nhật ký dịch vụ

Đọc `50` dòng nhật ký mới nhất từ `journalctl` để kiểm tra chi tiết lỗi của [preflight.sh](scripts/wsl/preflight.sh) hoặc `llama-server`.

```powershell
wsl.exe -d Ubuntu -u root -- journalctl -u local-ai@agent -n 50 --no-pager
```

## Xử lý sự cố theo mã thoát `10` đến `14`

Bảng sau tổng hợp ý nghĩa mã thoát `0` và các mã lỗi chuẩn từ `10` đến `14` trên toàn bộ bộ script.

| Mã thoát | Ý nghĩa | Script phát sinh | Nguyên nhân gốc |
| :--- | :--- | :--- | :--- |
| `0` | Thành công | Tất cả script | Thao tác hoàn tất hoặc trạng thái đích đã đạt chuẩn. |
| `10` | Lỗi GPU, VRAM hoặc đĩa | `preflight.sh`, `start-session.ps1`, `install-runtime.sh`, `fetch-model.sh` | Không truy cập được `/dev/dxg`, `nvidia-smi` lỗi, VRAM trống dưới `9500` MiB, hoặc thiếu dung lượng trống. |
| `11` | Vi phạm mạng hoặc dịch vụ cấm | `preflight.sh`, `start-session.ps1`, `smoke-test.ps1`, `update-wslconfig.ps1`, `sanitize-wsl.sh` | Cổng `9931` bị chiếm, lắng nghe ngoài `127.0.0.1`, thiếu mã `401`, dịch vụ cấm đang chạy, hoặc `.wslconfig` sai chuẩn. |
| `12` | Lỗi tham số, lược đồ hoặc SHA-256 | Tất cả script cài đặt, `preflight.sh`, `start-session.ps1`, `deploy-service.sh` | Sai cờ dòng lệnh, JSON hoặc `.env` sai định dạng, chứa byte `\r`, giấy phép không hợp lệ, hoặc sai `size_bytes` và `sha256`. |
| `13` | Quá thời gian chờ hoặc hủy chậm | `start-session.ps1`, `smoke-test.ps1` | `/health` không sẵn sàng trong `TimeoutSec` giây hoặc slot `0` giải phóng chậm hơn `500` ms khi hủy SSE. |
| `14` | Thiếu tệp hoặc thiếu quyền | `sanitize-wsl.sh`, `install-runtime.sh`, `fetch-model.sh`, `deploy-service.sh`, `preflight.sh`, `start-session.ps1`, `smoke-test.ps1` | Chạy thiếu quyền `root`, thiếu nhóm `video` hoặc `render`, thiếu tệp đầu vào, hoặc `api.key` ngắn hơn `32` ký tự. |

Ngoài các mã trên, `start-session.ps1`, `stop-session.ps1` và `smoke-test.ps1` trả mã `1` cho lỗi vận hành hoặc HTTP khác. Riêng `deploy-service.sh` trả mã `2` khi thiếu hoặc sai cờ `--role` và `--profile`.

### Khắc phục mã thoát `10`

Kiểm tra nhật ký dịch vụ trước để biết lỗi do VRAM hay do dung lượng đĩa.

1. Nếu [preflight.sh](scripts/wsl/preflight.sh) báo VRAM trống nhỏ hơn `LOCAL_AI_MIN_FREE_VRAM_MIB` là `9500` MiB theo [agent.env](profiles/agent.env), dừng phiên cũ bằng `stop-session.ps1`. Đóng các ứng dụng dùng GPU trên Windows, rồi kiểm tra lại VRAM trống.

   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts/windows/stop-session.ps1 -Role agent
   nvidia-smi.exe --query-gpu=memory.free,memory.used --format=csv
   wsl.exe -d Ubuntu -u root -- /usr/lib/wsl/lib/nvidia-smi --query-gpu=memory.free,memory.used --format=csv
   ```

2. Nếu [install-runtime.sh](scripts/wsl/install-runtime.sh) báo dưới `3072` MiB hoặc [fetch-model.sh](scripts/wsl/fetch-model.sh) báo thiếu dung lượng cho model và `10` GiB dự phòng, kiểm tra đĩa trong WSL2. Xóa trọng số thừa và thu gọn `ext4.vhdx` khi cần.

   ```powershell
   wsl.exe -d Ubuntu -- df -h /opt /var/lib/local-ai/models
   ```

### Khắc phục mã thoát `11`

Kiểm tra đúng thành phần trả về mã `11` và áp dụng lệnh sửa tương ứng.

1. Nếu `update-wslconfig.ps1 -CheckOnly` thoát mã `11`, chạy lại với `-Apply` rồi tắt WSL2.

   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts/windows/update-wslconfig.ps1 -Apply
   wsl.exe --shutdown
   Start-Sleep -Seconds 10
   ```

2. Nếu `sanitize-wsl.sh --check` thoát mã `11` hoặc [preflight.sh](scripts/wsl/preflight.sh) phát hiện `cloudflared.service` hay `snap.ollama.listener.service` đang chạy, vệ sinh lại dịch vụ nền WSL2.

   ```powershell
   wsl.exe -d Ubuntu -u root -- bash /mnt/f/huy/demo-llm-coding/scripts/wsl/sanitize-wsl.sh --apply
   wsl.exe -d Ubuntu -u root -- bash /mnt/f/huy/demo-llm-coding/scripts/wsl/sanitize-wsl.sh --check
   ```

3. Nếu [preflight.sh](scripts/wsl/preflight.sh) hoặc [smoke-test.ps1](scripts/windows/smoke-test.ps1) báo cổng `9931` đã bị chiếm hoặc lắng nghe sai địa chỉ, kiểm tra tiến trình giữ cổng trên cả WSL2 và Windows.

   ```powershell
   wsl.exe -d Ubuntu -u root -- ss -tlnp 'sport = :9931'
   Get-NetTCPConnection -LocalPort 9931
   ```

### Khắc phục mã thoát `12`

Đọc thông báo lỗi trên `stderr` hoặc `journalctl` để xác định tệp cấu hình, tham số hay gói tải gặp sự cố.

1. Nếu [preflight.sh](scripts/wsl/preflight.sh) hoặc [deploy-service.sh](scripts/wsl/deploy-service.sh) báo byte `\r` hoặc sai khóa trong hồ sơ, chuyển tệp nguồn về LF trên Ubuntu rồi triển khai lại dịch vụ.

   ```powershell
   wsl.exe -d Ubuntu -u root -- sed -i 's/\r$//' /mnt/f/huy/demo-llm-coding/profiles/agent.env
   wsl.exe -d Ubuntu -u root -- bash /mnt/f/huy/demo-llm-coding/scripts/wsl/deploy-service.sh --role agent --profile /mnt/f/huy/demo-llm-coding/profiles/agent.env
   ```

2. Nếu [install-runtime.sh](scripts/wsl/install-runtime.sh) hoặc [fetch-model.sh](scripts/wsl/fetch-model.sh) báo sai `size_bytes`, sai `sha256`, hoặc lỗi tải xuống, chạy lại lệnh cài đặt để tải bản sạch. Nếu một tệp `.gguf` đã tồn tại trên đĩa bị hỏng, xóa tệp đó trước khi chạy lại `fetch-model.sh`.

### Khắc phục mã thoát `13`

Kiểm tra xem `llama-server` đang nạp chậm hay gặp lỗi trong quá trình phục vụ.

```powershell
wsl.exe -d Ubuntu -u root -- systemctl status local-ai@agent.service --no-pager
wsl.exe -d Ubuntu -u root -- journalctl -u local-ai@agent -n 50 --no-pager
```

Nếu quá trình nạp nguội từ đĩa mất hơn `60` giây, tăng thời gian chờ khi khởi động phiên.

```powershell
powershell -ExecutionPolicy Bypass -File scripts/windows/start-session.ps1 -Role agent -TimeoutSec 120
```

Nếu [smoke-test.ps1](scripts/windows/smoke-test.ps1) báo slot `0` giải phóng chậm hơn `500` ms, dừng phiên rồi khởi động lại trước khi chạy lại kiểm tra.

### Khắc phục mã thoát `14`

Kiểm tra quyền thực thi `root` và sự tồn tại của model active cùng khóa API.

```powershell
wsl.exe -d Ubuntu -u root -- ls -la /var/lib/local-ai/models/active-agent.gguf /etc/local-ai/
```

Nếu thiếu model, chạy lại [fetch-model.sh](scripts/wsl/fetch-model.sh) với `--activate-role agent`. Nếu thiếu `/etc/local-ai/agent.env` hoặc `/etc/local-ai/api.key`, chạy lại [deploy-service.sh](scripts/wsl/deploy-service.sh) với tùy chọn `-u root`.

## Rollback

Thực hiện đúng trình tự dừng dịch vụ, khôi phục đích trỏ hoặc tệp cấu hình, rồi kiểm tra lại sau khi bật phiên.

### Rollback phiên bản runtime

Dừng dịch vụ trước khi đổi symlink `/opt/local-ai/current` về thư mục bản phát hành cũ trong `/opt/local-ai/releases/`.

```powershell
powershell -ExecutionPolicy Bypass -File scripts/windows/stop-session.ps1 -Role agent
wsl.exe -d Ubuntu -u root -- ls -d /opt/local-ai/releases/*
wsl.exe -d Ubuntu -u root -- ln -sfn /opt/local-ai/releases/<old-tag> /opt/local-ai/current
powershell -ExecutionPolicy Bypass -File scripts/windows/start-session.ps1 -Role agent -TimeoutSec 60
powershell -ExecutionPolicy Bypass -File scripts/windows/smoke-test.ps1 -Port 9931
```

### Rollback model GGUF

Dừng dịch vụ trước khi trỏ lại `/var/lib/local-ai/models/active-agent.gguf` sang tệp trọng số cũ đã lưu sẵn.

```powershell
powershell -ExecutionPolicy Bypass -File scripts/windows/stop-session.ps1 -Role agent
wsl.exe -d Ubuntu -u root -- ln -sfn /var/lib/local-ai/models/<old-model>.gguf /var/lib/local-ai/models/active-agent.gguf
powershell -ExecutionPolicy Bypass -File scripts/windows/start-session.ps1 -Role agent -TimeoutSec 60
powershell -ExecutionPolicy Bypass -File scripts/windows/smoke-test.ps1 -Port 9931
```

Bạn cũng có thể dùng [fetch-model.sh](scripts/wsl/fetch-model.sh) với `--model-id <old-model-id> --activate-role agent` để xác minh SHA-256 trước khi đổi symlink.

```powershell
wsl.exe -d Ubuntu -u root -- bash /mnt/f/huy/demo-llm-coding/scripts/wsl/fetch-model.sh --manifest /mnt/f/huy/demo-llm-coding/manifest/models.lock.json --model-id <old-model-id> --activate-role agent
```

### Rollback tệp `.wslconfig`

Mỗi lần [update-wslconfig.ps1](scripts/windows/update-wslconfig.ps1) thay đổi tệp, script lưu bản sao lưu tại `C:\Users\<user>\.wslconfig.bak.<timestamp>`. Liệt kê các bản sao lưu, chép bản cần khôi phục đè lên `.wslconfig`, rồi tắt WSL2 trong `10` giây.

```powershell
Get-ChildItem "$env:USERPROFILE\.wslconfig.bak.*"
Copy-Item -LiteralPath "$env:USERPROFILE\.wslconfig.bak.<timestamp>" -Destination "$env:USERPROFILE\.wslconfig" -Force
wsl.exe --shutdown
Start-Sleep -Seconds 10
```

### Kiểm tra và khôi phục dịch vụ nền WSL2

Kiểm tra trạng thái gốc trước khi vệ sinh trong tệp `/var/backups/local-ai/wsl-services-state.json`. Tệp này do [sanitize-wsl.sh](scripts/wsl/sanitize-wsl.sh) tạo với quyền `0600` thuộc `root` và đã lọc bỏ khóa bí mật của `cloudflared`.

```powershell
wsl.exe -d Ubuntu -u root -- cat /var/backups/local-ai/wsl-services-state.json
```

Để bật lại một dịch vụ theo trạng thái ban đầu, chạy lệnh `systemd` hoặc `snap` tương ứng dưới quyền `root`. Nếu bật lại `cloudflared.service` hoặc `snap.ollama.listener.service`, dừng `local-ai@agent.service` trước vì [preflight.sh](scripts/wsl/preflight.sh) sẽ chặn khởi động với mã `11` khi hai dịch vụ này đang chạy.

```powershell
wsl.exe -d Ubuntu -u root -- systemctl enable --now ssh.socket ssh.service
wsl.exe -d Ubuntu -u root -- systemctl enable --now cloudflared.service
wsl.exe -d Ubuntu -u root -- systemctl unmask snap.ollama.listener.service
wsl.exe -d Ubuntu -u root -- systemctl enable --now snap.ollama.listener.service
```

Nếu `snap.ollama.listener.service` bị tắt thông qua Snap trên hệ thống của bạn, khôi phục bằng `snap start --enable ollama.listener`.

## Thu gọn `ext4.vhdx`

Sau khi xóa các tệp `.gguf` không dùng trong `/var/lib/local-ai/models/`, đĩa ảo `ext4.vhdx` chưa tự trả dung lượng về ổ `C:` trên Windows 10 Pro. Bạn cần nén đĩa ảo ngoại tuyến theo bốn bước sau.

1. Dừng `local-ai@agent.service`, rồi kiểm tra đích trỏ của `active-agent.gguf` để tránh xóa nhầm tệp đang dùng. Xóa các tệp `.gguf` và `.sha256` dư thừa.

   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts/windows/stop-session.ps1 -Role agent
   wsl.exe -d Ubuntu -u root -- ls -la /var/lib/local-ai/models/
   wsl.exe -d Ubuntu -u root -- rm -f /var/lib/local-ai/models/<unused-model>.gguf /var/lib/local-ai/models/.<unused-model>.gguf.sha256
   ```

2. Tắt toàn bộ WSL2, chờ `10` giây, và xác nhận không còn bản phân phối nào đang chạy.

   ```powershell
   wsl.exe --shutdown
   Start-Sleep -Seconds 10
   wsl.exe --list --running
   ```

3. Tìm đường dẫn đầy đủ tới tệp `ext4.vhdx` của Ubuntu.

   ```powershell
   Get-ChildItem "$env:LOCALAPPDATA\Packages\CanonicalGroupLimited.Ubuntu*\LocalState\ext4.vhdx" | Select-Object -ExpandProperty FullName
   ```

4. Mở PowerShell với quyền Administrator và thu gọn `ext4.vhdx` bằng một trong hai cách sau. Nếu máy đã cài mô-đun Hyper-V PowerShell, chạy lệnh `Optimize-VHD`.

   ```powershell
   Optimize-VHD -Path "<path>\ext4.vhdx" -Mode Full
   ```

   Nếu không có mô-đun Hyper-V, chạy `diskpart` trong PowerShell quyền Administrator rồi nhập lần lượt các lệnh sau bên trong dấu nhắc `DISKPART>`.

   ```text
   select vdisk file="<path>\ext4.vhdx"
   attach vdisk readonly
   compact vdisk
   detach vdisk
   exit
   ```

## Tích hợp client

Dùng các tài liệu sau để kết nối IDE hoặc công cụ bên ngoài tới `http://127.0.0.1:9931/v1`.

- Thiết lập extension OpenVSX trên Antigravity IDE tại [openvsx-setup.md](clients/antigravity/openvsx-setup.md).
- Mẫu cấu hình phím tắt tránh xung đột với phím tắt mặc định của Antigravity IDE tại [keybindings.sample.json](clients/antigravity/keybindings.sample.json).
- Đặc tả HTTP API chuẩn OpenAI độc lập cho mọi CLI và SDK bên ngoài tại [client-contract.md](clients/generic-openai/client-contract.md).
- Hồ sơ dự phòng cho dịch vụ FIM v1.1 với alias `local-coder-fim` trên cổng `9932` tại [fim.env.example](profiles/fim.env.example).

