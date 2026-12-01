# Cấu trúc phân rã công việc (Work Breakdown Structure): Local AI System

**Mục tiêu.** Phân rã toàn bộ bản thiết kế đã phê duyệt tại [architecture_rfc.md](file:///C:/Users/huyquoc/.gemini/antigravity/brain/d15666ae-e530-45cc-8353-1c9e867a9f54/architecture_rfc.md) và [interrogation_decisions.md](file:///C:/Users/huyquoc/.gemini/antigravity/brain/d15666ae-e530-45cc-8353-1c9e867a9f54/interrogation_decisions.md) thành 5 cột mốc (`M1` đến `M5`), 5 pha triển khai (`P1` đến `P5`), 6 luồng công việc (`WS-1` đến `WS-6`), 10 Epic (`E1` đến `E10`), 30 Task (`T-101` đến `T-503`) và 92 Subtask có thể kiểm chứng độc lập.

**Trạng thái giai đoạn.** `07. Implementation Planning` (Chỉ lập kế hoạch, chưa thực thi mã nguồn hay thay đổi hệ thống).

---

## 1. Cột mốc dự án (Milestones)

| Mã cột mốc | Tên cột mốc | Pha hoàn tất | Cổng chất lượng bắt buộc | Tiêu chí bàn giao định lượng |
| :--- | :--- | :--- | :--- | :--- |
| `M1` | Nền tảng kho mã, WSL2 sạch và Runtime `b12864` sẵn sàng | `P1` | `IC-1`, `G1`, `G2` | `.wslconfig` sạch cảnh báo, `cloudflared` và `snap.ollama` cùng `ssh.socket` đã dừng, `/opt/local-ai/current/llama-server` khớp SHA-256, chốt xong `DR-11a` (vòng đời 90s) và `DR-11b` (ngưỡng VRAM `/dev/dxg`). |
| `M2` | Chốt Model Coding chính thức qua thực nghiệm | `P2` | `IC-2`, `G3` | Các tệp GGUF ứng viên trên `/var/lib/local-ai/models` khớp SHA-256, hoàn tất 5 lượt đo `llama-bench` và 5 bài gọi tool JSON đa tệp, chốt `DR-10` với `tg128 >= 25 tok/s` và `0` lỗi cú pháp JSON. |
| `M3` | Dịch vụ `systemd` cô lập và phiên On-Demand hoàn tất | `P3` | `IC-3`, `G4` | `local-ai@agent.service` chạy dưới user `local-ai` sandboxed, chỉ mở `127.0.0.1:9931`, khóa Bearer chặn `401`, hủy stream SSE dừng sinh mã dưới `500 ms` (`DR-11c`) và thu hồi 100% VRAM khi dừng phiên. |
| `M4` | Tích hợp đầu cuối Antigravity IDE `v2.8.0` và hợp đồng API | `P4` | `IC-4`, `G5` | Extension OpenVSX trong Antigravity IDE kết nối `http://127.0.0.1:9931/v1` (`local-coder-agent`), không xung đột phím tắt, hoàn thành tác vụ tạo bản vá đa tệp với 0 kết nối mạng ra ngoài `127.0.0.1`. |
| `M5` | Hoàn tất thẩm định độc lập, sẵn sàng `Human Gate 2` | `P5` | `V-FINAL` (`Human Gate 2`) | Đạt 100% bài kiểm thử hồi quy Cold-Start, tính lũy đẳng script, quy trình Rollback và kiểm toán bảo mật độc lập trên mô hình khác họ trước khi trình chủ dự án phê duyệt phát hành (`10. Release Approval`). |

---

## 2. Luồng công việc chuyên môn (Workstreams)

| Mã luồng | Tên luồng công việc | Phạm vi trách nhiệm kỹ thuật | Vai trò chủ trì |
| :--- | :--- | :--- | :--- |
| `WS-1` | Quản trị dự án, khung kho mã và tài liệu gốc | Khởi tạo cây thư mục Git, `.gitignore`, `.gitattributes`, `README.md`, điều phối nhánh, nhật ký quyết định `.audit/decisions.tsv` và hồ sơ cổng phê duyệt. | `ROLE-LEAD` |
| `WS-2` | Hạ tầng Windows, WSL2 và giám sát `systemd` | Chuẩn hóa `.wslconfig`, kiểm toán và vệ sinh daemon nền (`DR-08`), đóng gói `systemd/local-ai@.service` và triển khai `deploy-service.sh`. | `ROLE-INFRA` |
| `WS-3` | Runtime `llama.cpp` và cổng chặn tài nguyên | Khóa `manifest/runtime.lock.json`, cài đặt `install-runtime.sh`, cổng tiền kiểm `preflight.sh` và quản lý hồ sơ `profiles/agent.env`, `profiles/fim.env.example`. | `ROLE-RUNTIME` |
| `WS-4` | Cung ứng trọng số GGUF và đánh giá định lượng Model | Khóa `manifest/models.lock.json`, tải nguyên tử `fetch-model.sh`, bộ đo `benchmark.sh` và phân tích số liệu chọn model tại cổng `G3` (`DR-10`). | `ROLE-MODEL` |
| `WS-5` | Điều khiển phiên On-Demand và tích hợp Client | Xây dựng `start-session.ps1`, `stop-session.ps1` (`DR-09`), đặc tả `client-contract.md` và cấu hình tích hợp OpenVSX cùng phím tắt cho Antigravity IDE (`ADR-007`). | `ROLE-API`, `ROLE-AGY` |
| `WS-6` | Kiểm thử tự động, nghiệm thu cổng và kiểm toán bảo mật | Xây dựng bộ unit test ngoại tuyến, `smoke-test.ps1`, đo kiểm độc lập tại các cổng `G1` đến `G5` và rà soát bảo mật 5 lớp độc lập. | `ROLE-QA`, `ROLE-SEC` |

---

## 3. Cây phân rã Pha, Epic, Task và Subtask

### Pha `P1`: Khởi tạo khung mã nguồn, vệ sinh môi trường WSL2, cài đặt Runtime và Cổng `G1`, `G2` (`M1`)

#### Epic `E1`: Khởi tạo kho mã nguồn và khóa Manifest tĩnh (`WS-1`, `WS-3`, `WS-4`)
- **`T-101`** (`WS-1`, `ROLE-LEAD`): Khởi tạo cấu trúc thư mục kho mã, `.gitignore` và `.gitattributes`
  - `T-101.1`: Tạo khung thư mục chuẩn (`manifest/`, `profiles/`, `systemd/`, `scripts/wsl/`, `scripts/windows/`, `clients/antigravity/`, `clients/generic-openai/`, `tests/wsl/`, `tests/windows/`).
  - `T-101.2`: Viết `.gitignore` chặn tuyệt đối `*.gguf`, `*.part`, `*.key`, `*.bak*`, `.audit/` và các tệp nhật ký thực thi thô.
  - `T-101.3`: Viết `.gitattributes` ép kết thúc dòng `LF` cho `*.sh`, `*.service`, `*.env`, `*.env.example`, `*.json` và `CRLF` cho `*.ps1` (`RTD-04`).
- **`T-102`** (`WS-3`, `ROLE-RUNTIME`): Tạo và xác thực lược đồ `manifest/runtime.lock.json`
  - `T-102.1`: Ghi tệp `manifest/runtime.lock.json` theo đúng lược đồ mục 5.1 của RFC cho bản `b12864` (`ubuntu-cuda-13.5-x64`).
  - `T-102.2`: Kiểm tra cú pháp JSON, định dạng hex 64 ký tự của trường `sha256` và giao thức `https://` của các URL tải về.
- **`T-103`** (`WS-4`, `ROLE-MODEL`): Tạo và xác thực lược đồ `manifest/models.lock.json`
  - `T-103.1`: Ghi tệp `manifest/models.lock.json` theo đúng lược đồ mục 5.2 của RFC gồm 4 bản ghi GGUF và danh sách `allowed_licenses`.
  - `T-103.2`: Xác thực tính duy nhất của `id`, kiểu số nguyên dương của `size_bytes`, định dạng `sha256` và giá trị `license` thuộc `["Apache-2.0", "MIT"]`.

#### Epic `E2`: Xây dựng công cụ vệ sinh môi trường và cài đặt Runtime (`WS-2`, `WS-3`, `WS-6`)
- **`T-104`** (`WS-2`, `ROLE-INFRA`): Xây dựng `scripts/windows/update-wslconfig.ps1`
  - `T-104.1`: Cài đặt bộ phân tích và ghi tệp INI cho `C:\Users\huyquoc\.wslconfig` hỗ trợ hai chế độ `-CheckOnly` và `-Apply`.
  - `T-104.2`: Tự động tạo bản sao lưu có dấu thời gian `.wslconfig.bak.<timestamp>` trước khi xóa `networkingMode=Mirrored` cùng `firewall=false`, giữ nguyên `processors=10` và đặt `[general] instanceIdleTimeout=-1`, `[wsl2] vmIdleTimeout=-1`, `localhostForwarding=true`.
  - `T-104.3`: Chuẩn hóa mã thoát (`0` sạch, `11` phát hiện khóa vi phạm ở chế độ `-CheckOnly`, `12` lỗi cú pháp tệp).
- **`T-105`** (`WS-2`, `ROLE-INFRA`): Xây dựng `scripts/wsl/sanitize-wsl.sh`
  - `T-105.1`: Cài đặt chế độ `--check` không cần quyền `root` để kiểm tra trạng thái `snap.ollama.listener.service`, `cloudflared.service`, `ssh.socket`, `ssh.service` và trả mã thoát `0` hoặc `11`.
  - `T-105.2`: Cài đặt bước chụp ảnh trạng thái trước thay đổi vào `/var/backups/local-ai/wsl-services-state.json` (`0600 root:root`), ẩn toàn bộ token nhạy cảm của `cloudflared` (`RTD-06`).
  - `T-105.3`: Cài đặt chế độ `--apply` lũy đẳng (dừng và mask `snap.ollama.listener.service`, dừng và disable `cloudflared.service`, `ssh.socket`, `ssh.service`, xác minh `postgresql@18-main` và `redis-server` vẫn hoạt động bình thường).
- **`T-106`** (`WS-3`, `ROLE-RUNTIME`): Xây dựng `scripts/wsl/install-runtime.sh`
  - `T-106.1`: Dùng `python3` chuẩn đọc `manifest/runtime.lock.json` (`RTD-01`), kiểm tra tính lũy đẳng nếu `/opt/local-ai/releases/<tag>/llama-server` đã tồn tại và khớp mã băm.
  - `T-106.2`: Tải `runtime` và `cudart` vào thư mục tạm `.tmp`, đối chiếu `size_bytes` và `sha256sum` (sai xóa ngay và trả mã `12`).
  - `T-106.3`: Giải nén vào thư mục staging, chuẩn hóa vị trí binary cùng các tệp `.so*`, chạy `ldd` kiểm tra không thiếu thư viện động (`RTD-01`) rồi mới trỏ nguyên tử `/opt/local-ai/current` bằng `ln -sfn`.
- **`T-107`** (`WS-6`, `ROLE-QA`): Xây dựng và chạy bộ kiểm thử ngoại tuyến Pha 1 (`tests/wsl/test-phase1-offline.sh`)
  - `T-107.1`: Viết bài test giả lập lỗi mã băm `sha256`, thiếu khóa JSON và chứa ký tự `\r` để xác nhận `install-runtime.sh` trả đúng mã thoát `12`.
  - `T-107.2`: Viết bài test giả lập trạng thái dịch vụ để xác nhận `sanitize-wsl.sh --check` và `update-wslconfig.ps1 -CheckOnly` trả đúng mã `0` hoặc `11`.
  - `T-107.3`: Chạy `bash -n`, kiểm tra cú pháp PowerShell AST và xác nhận cổng tích hợp `IC-1` xanh 100%.

#### Epic `E3`: Thực thi vệ sinh hạ tầng thực tế và nghiệm thu Cổng `G1`, `G2` (`WS-2`, `WS-3`, `WS-6`)
- **`T-108`** (`WS-2`, `ROLE-INFRA` thực thi, `ROLE-SEC` kiểm toán): Thực thi làm sạch `.wslconfig` và vệ sinh WSL2 Ubuntu (`DR-08`)
  - `T-108.1`: Chạy `update-wslconfig.ps1 -Apply`, thực hiện `wsl.exe --shutdown`, chờ đủ 8 giây và khởi động lại Ubuntu.
  - `T-108.2`: Chạy `sanitize-wsl.sh --apply`, sau đó xác nhận `sanitize-wsl.sh --check` trả mã `0` và `postgresql@18-main` cùng `redis-server` vẫn `active`.
  - `T-108.3`: `ROLE-SEC` kiểm tra độc lập bảng socket (`ss -tulpn` và `Get-NetTCPConnection`) và lập biên bản `.audit/security-audit-phase1.md`.
- **`T-109`** (`WS-3`, `ROLE-RUNTIME`): Cài đặt thực tế `llama.cpp` `b12864` vào `/opt/local-ai`
  - `T-109.1`: Chạy `install-runtime.sh --manifest manifest/runtime.lock.json` trên phân vùng `ext4` của WSL2.
  - `T-109.2`: Chạy `/opt/local-ai/current/llama-server --version` và `/opt/local-ai/current/llama-bench --list-devices` xác nhận nhận diện đúng `NVIDIA GeForce RTX 3060` qua CUDA 13.5.
  - `T-109.3`: Chạy lại `install-runtime.sh` lần thứ hai để chứng minh tính lũy đẳng kết thúc dưới 2 giây với mã thoát `0`.
- **`T-110`** (`WS-6`, `ROLE-QA`): Thực nghiệm và nghiệm thu Cổng `G1` (Vòng đời WSL2 90 giây trên Windows 10)
  - `T-110.1`: Khởi chạy một unit `systemd-run` tạm thời bên trong Ubuntu, đóng toàn bộ tiến trình `wsl.exe` trên Windows và bắt đầu đếm giờ 90 giây.
  - `T-110.2`: Kiểm tra trạng thái máy ảo Ubuntu và tiến trình thử nghiệm ở mốc 30 giây, 60 giây và 90 giây.
  - `T-110.3`: Ghi bằng chứng vào `.audit/verification-g1.log` và chốt quyết định `DR-11a` (cờ `KeepAliveMode` là `disabled` nếu VM sống, hoặc `enabled` nếu VM tự tắt) trong `.audit/decisions.tsv`.
- **`T-111`** (`WS-6`, `ROLE-QA`): Thực nghiệm biên bộ nhớ `/dev/dxg` WDDM và nghiệm thu Cổng `G2` (`DR-11b`)
  - `T-111.1`: Đo mức VRAM nền thực tế trên Windows (`nvidia-smi.exe` và bộ đếm `\GPU Adapter Memory(*)\Shared Usage`) khi đang mở Antigravity IDE và trình duyệt.
  - `T-111.2`: Chạy phép thử cấp phát bậc thang qua `libcuda.so.1` (`cuMemAlloc_v2`) và chạy `llama-server --fit off -ngl 999` vượt ngưỡng có giới hạn `timeout 30s` (`RTD-08`) để xác định `/dev/dxg` báo lỗi `cudaErrorMemoryAllocation` tức thời hay đẩy sang Shared GPU Memory.
  - `T-111.3`: Ghi bằng chứng vào `.audit/verification-g2.log` và khóa công thức tính biên an toàn `LOCAL_AI_MIN_FREE_VRAM_MIB` trong `.audit/decisions.tsv`.

---

### Pha `P2`: Tải trọng số GGUF, Benchmark đối kháng Model và Cổng `G3` (`M2`)

#### Epic `E4`: Xây dựng công cụ tải trọng số, khung đo `benchmark.sh` và hồ sơ cấu hình (`WS-3`, `WS-4`, `WS-6`)
- **`T-201`** (`WS-4`, `ROLE-MODEL`): Xây dựng `scripts/wsl/fetch-model.sh`
  - `T-201.1`: Kiểm tra trường `license` thuộc `["Apache-2.0", "MIT"]` (sai trả mã `12`) và dung lượng trống trên `/` lớn hơn `size_bytes + 10 GiB` (thiếu trả mã `10`).
  - `T-201.2`: Ghép URL bất biến theo `hf_revision` (`RTD-05`), tải tiếp tục vào `<filename>.part` bằng `curl -C -`, đối chiếu `size_bytes` và `sha256sum` (sai xóa `.part` và trả mã `12`).
  - `T-201.3`: Đổi tên nguyên tử sang `<filename>` (`0644`) và cập nhật symlink `/var/lib/local-ai/models/active-<role>.gguf` khi truyền `--activate-role`.
- **`T-202`** (`WS-3`, `ROLE-RUNTIME`): Xây dựng `profiles/agent.env` và `profiles/fim.env.example`
  - `T-202.1`: Khởi tạo `profiles/agent.env` với đầy đủ 16 biến mục 5.3 của RFC và ngưỡng `LOCAL_AI_MIN_FREE_VRAM_MIB` từ kết quả cổng `G2`.
  - `T-202.2`: Khởi tạo `profiles/fim.env.example` cấu hình cổng `9932`, alias `local-coder-fim` và context `8192` dự phòng cho lộ trình v1.1.
- **`T-203`** (`WS-4`, `ROLE-MODEL`): Xây dựng `scripts/wsl/benchmark.sh`
  - `T-203.1`: Đóng gói lệnh chạy `/opt/local-ai/current/llama-bench` với đúng cờ sản xuất (`-ngl 999 -fa 1 -ctk q8_0 -ctv q8_0 -b 2048 -ub 512 -r 5`) tại các độ sâu ngữ cảnh `0`, `4096`, `16384`, `31744` và xuất JSON định lượng.
  - `T-203.2`: Thiết kế bộ 5 kịch bản gọi hàm sửa nhiều tệp thực tế (đọc tệp, tìm kiếm biểu thức, áp bản vá, chạy test, tổng hợp kết quả) gửi vào `POST /v1/chat/completions` với `--jinja`.
  - `T-203.3`: Tự động chấm điểm tỷ lệ JSON hợp lệ theo lược đồ công cụ, phát hiện rò rỉ thẻ `<think>` vào đối số hàm, ghi nhận đỉnh VRAM/Shared GPU Memory và tính hiệu suất băng thông so với trần `360 GB/s`.
- **`T-204`** (`WS-6`, `ROLE-QA`): Xây dựng và chạy bộ kiểm thử ngoại tuyến Pha 2 (`tests/wsl/test-phase2-offline.sh`)
  - `T-204.1`: Giả lập manifest có giấy phép bị cấm (`MNPL-0.1`), thiếu dung lượng ổ đĩa và sai `sha256` để xác nhận `fetch-model.sh` trả đúng mã thoát `12` và `10`, đồng thời dọn sạch tệp `.part`.
  - `T-204.2`: Kiểm thử bộ chấm điểm JSON tool-call của `benchmark.sh` trên cả dữ liệu mẫu đạt chuẩn và dữ liệu mẫu lỗi cú pháp hoặc rò thẻ `<think>`.
  - `T-204.3`: Xác nhận cổng tích hợp `IC-2` xanh 100% trước khi tải tệp trọng số nhiều gigabyte.

#### Epic `E5`: Tải trọng số thực tế, thực thi đối kháng Model và nghiệm thu Cổng `G3` (`WS-3`, `WS-4`, `WS-6`)
- **`T-205`** (`WS-4`, `ROLE-MODEL`): Tải và xác minh `sha256sum` các model ứng viên trên `ext4`
  - `T-205.1`: Chạy `fetch-model.sh` tải `qwen3.5-9b-q6_k` (`7.46 GB`) và `mellum2.1-12b-thinking-q4_k_m` (`8.07 GB`), kèm `mellum2.1-12b-thinking-mtp-q4_k_m` nếu cần đối chứng tốc độ MTP.
  - `T-205.2`: Kiểm tra dung lượng trống còn lại trên ổ `C:` và xác nhận tính lũy đẳng khi gọi lại `fetch-model.sh`.
- **`T-206`** (`WS-4`, `ROLE-MODEL` đo, `ROLE-QA` thẩm định, `ROLE-RUNTIME` khóa cấu hình): Thực thi đối kháng Model và nghiệm thu Cổng `G3` (`DR-10`)
  - `T-206.1`: Đảm bảo GPU không có tải ngoại lai, chạy xen kẽ 5 lượt đo giữa `qwen3.5-9b-q6_k` và `mellum2.1-12b-thinking-q4_k_m` theo đúng quy tắc của `benchmark-checklist`.
  - `T-206.2`: `ROLE-QA` kiểm tra độc lập bảng kết quả `.audit/g3-benchmark-report.md` (yêu cầu đạt: `tg128 >= 25 tok/s` tại 32k, `5/5` kịch bản tool JSON đạt 100% qua các lượt chạy, `Shared Usage` tăng dưới `64 MiB`).
  - `T-206.3`: Kích hoạt symlink `/var/lib/local-ai/models/active-agent.gguf` vào model chiến thắng, khóa giá trị cuối `LOCAL_AI_MIN_FREE_VRAM_MIB` trong `profiles/agent.env` và ghi quyết định đóng `DR-10` vào `.audit/decisions.tsv`.

---

### Pha `P3`: Đóng gói dịch vụ `systemd`, điều khiển phiên On-Demand và Cổng `G4` (`M3`)

#### Epic `E6`: Xây dựng cổng tiền kiểm `preflight.sh` và dịch vụ cô lập `systemd` (`WS-2`, `WS-3`)
- **`T-301`** (`WS-3`, `ROLE-RUNTIME`): Xây dựng `scripts/wsl/preflight.sh`
  - `T-301.1`: Kiểm tra sự tồn tại, không chứa ký tự `\r` và tính hợp lệ kiểu dữ liệu của toàn bộ 16 biến trong `/etc/local-ai/<role>.env` theo mục 5.3 của RFC (sai trả mã `12` hoặc `14`).
  - `T-301.2`: Kiểm tra cứng `LOCAL_AI_HOST == "127.0.0.1"`, cổng `LOCAL_AI_PORT` chưa bị chiếm (`ss -H -tln`) và `cloudflared.service` cùng `snap.ollama.listener.service` không `active` (vi phạm trả mã `11`).
  - `T-301.3`: Kiểm tra quyền truy cập `/dev/dxg`, quyền đọc GGUF cùng `/etc/local-ai/api.key` (độ dài tối thiểu 32 ký tự, sai trả `14`) và truy vấn `nvidia-smi` bảo đảm `free_mib >= LOCAL_AI_MIN_FREE_VRAM_MIB` (thiếu trả `10`).
- **`T-302`** (`WS-2`, `ROLE-INFRA`): Xây dựng `systemd/local-ai@.service` và `scripts/wsl/deploy-service.sh`
  - `T-302.1`: Viết `systemd/local-ai@.service` khớp chính xác mục 3.4 của RFC (`User=local-ai`, `MemoryMax=12G`, `NoNewPrivileges=true`, `ProtectSystem=strict`, `ProtectHome=true`, `ReadOnlyPaths=...`).
  - `T-302.2`: Viết `scripts/wsl/deploy-service.sh` tạo tài khoản hệ thống `local-ai` (`/usr/sbin/nologin`), kiểm tra nhóm `video`/`render`, sinh khóa CSPRNG 32 byte dạng hex vào `/etc/local-ai/api.key` (`0640 root:local-ai`) nếu chưa có.
  - `T-302.3`: Cài đặt nguyên tử `/opt/local-ai/scripts/preflight.sh` (`0755 root:root`, `RTD-03`), `/etc/local-ai/<role>.env` (`0640 root:local-ai`), `/etc/systemd/system/local-ai@.service` và gọi `systemctl daemon-reload`.

#### Epic `E7`: Xây dựng điều khiển phiên Windows PowerShell và `smoke-test.ps1` (`WS-5`, `WS-6`)
- **`T-303`** (`WS-5`, `ROLE-API`): Xây dựng `scripts/windows/start-session.ps1` và `scripts/windows/stop-session.ps1`
  - `T-303.1`: Cài đặt `start-session.ps1` kích hoạt `local-ai@$Role` qua `wsl.exe`, thăm dò `http://127.0.0.1:9931/health` mỗi `500 ms` tới khi nhận `200 OK` (quá `TimeoutSec` trả mã `13`, nếu unit fail thì đọc mã thoát `ExecStartPre` trả đúng `10`/`11`/`12`/`14`).
  - `T-303.2`: Tích hợp cơ chế giữ phiên nền (`$env:LOCALAPPDATA\local-ai\session-agent.pid`, `RTD-07`) theo kết quả thực nghiệm của cổng `G1`.
  - `T-303.3`: Cài đặt `stop-session.ps1` dừng unit `systemd`, dọn tiến trình giữ phiên nếu có, xác nhận tiến trình `llama-server` đã thoát hoàn toàn và báo cáo lượng VRAM trống thu hồi từ `nvidia-smi.exe`.
- **`T-304`** (`WS-6`, `ROLE-QA`): Xây dựng `scripts/windows/smoke-test.ps1` và bộ kiểm thử ngoại tuyến Pha 3
  - `T-304.1`: Viết `smoke-test.ps1` đọc khóa Bearer trong bộ nhớ (`RTD-02`), kiểm tra tự động 4 điều kiện: chỉ mở `127.0.0.1:$Port` trên Windows, không có khóa trả `401`, có khóa nhận phản hồi từ `local-coder-agent`, và hủy luồng SSE qua `CancellationTokenSource` dừng sinh token dưới `500 ms`.
  - `T-304.2`: Viết `tests/wsl/test-preflight-offline.sh` kiểm thử đầy đủ 5 mã lỗi (`10`, `11`, `12`, `14`) và trường hợp thành công (`0`) của `preflight.sh` thông qua mock `nvidia-smi` và `systemctl`.
  - `T-304.3`: Viết `tests/windows/test-session-scripts.ps1` kiểm tra cú pháp PowerShell, xử lý tham số và hành vi mã thoát `13` khi hết thời gian chờ.

#### Epic `E8`: Triển khai dịch vụ `local-ai@agent.service` và nghiệm thu Cổng `G4` (`WS-2`, `WS-6`)
- **`T-305`** (`WS-2`, `ROLE-QA` kiểm tra `IC-3`, `ROLE-INFRA` triển khai): Chạy `IC-3` và triển khai `deploy-service.sh`
  - `T-305.1`: Hợp nhất nhánh công việc Pha 3, chạy toàn bộ `test-preflight-offline.sh` và `test-session-scripts.ps1` xác nhận cổng tích hợp `IC-3` xanh.
  - `T-305.2`: Thực thi `deploy-service.sh --role agent --profile profiles/agent.env` trong WSL2 Ubuntu và kiểm tra quyền octal của `/etc/local-ai` (`0750`), `api.key` (`0640`), `agent.env` (`0640`).
- **`T-306`** (`WS-6`, `ROLE-QA` đo kiểm, `ROLE-SEC` kiểm toán): Thực thi vòng đời On-Demand và nghiệm thu Cổng `G4` (`DR-11c`)
  - `T-306.1`: Chạy `start-session.ps1`, ghi nhận thời gian khởi động nguội tới `/health 200`, sau đó chạy `smoke-test.ps1` xác minh đủ 4 điều kiện và đo thời gian dừng sinh token trong `journalctl` sau khi ngắt SSE (`< 500 ms`).
  - `T-306.2`: Kiểm chứng trường hợp âm tính (tạm đặt ngưỡng VRAM cao giả định trong bản test tạm hoặc gọi sai khóa, gọi kèm `Origin: https://evil.example`) để xác nhận cơ chế fail-closed và chặn CORS hoạt động thật.
  - `T-306.3`: Chạy `stop-session.ps1`, xác nhận thu hồi 100% VRAM của tiến trình, lưu bằng chứng vào `.audit/verification-g4.log` và chốt `DR-11c` trong `.audit/decisions.tsv`.

---

### Pha `P4`: Tích hợp Antigravity IDE, đặc tả Client Contract và Cổng `G5` (`M4`)

#### Epic `E9`: Đóng gói tích hợp Antigravity IDE, hợp đồng OpenAI chung và tài liệu vận hành (`WS-1`, `WS-5`, `WS-6`)
- **`T-401`** (`WS-5`, `ROLE-AGY`): Xây dựng `clients/antigravity/openvsx-setup.md` và `clients/antigravity/keybindings.sample.json`
  - `T-401.1`: Biên soạn hướng dẫn từng bước cài đặt extension tham chiếu từ kho OpenVSX (`Cline`, `Roo Code` hoặc `Kilo Code`) trên Antigravity IDE `v2.8.0`, cấu hình Base URL `http://127.0.0.1:9931/v1`, Model ID `local-coder-agent` và quy trình nạp khóa vào `SecretStorage` qua clipboard không lưu tệp văn bản (`RTD-02`).
  - `T-401.2`: Viết `clients/antigravity/keybindings.sample.json` gỡ xung đột `Ctrl+L`, `Ctrl+Shift+L`, `Alt+Enter` (kèm mục chú thích dự phòng `Tab` cho v1.1 FIM) và kiểm tra cú pháp JSON hợp lệ.
- **`T-402`** (`WS-5`, `ROLE-API`): Xây dựng `clients/generic-openai/client-contract.md`
  - `T-402.1`: Đặc tả hợp đồng HTTP/1.1 trên `http://127.0.0.1:9931/v1` cho CLI, Python/Node SDK và IDE khác (yêu cầu dùng IPv4 `127.0.0.1` thay cho `localhost`, header Bearer, cấu trúc SSE và `reasoning_content`).
  - `T-402.2`: Liệt kê rõ các tổ hợp tham số bị `llama-server` từ chối HTTP `400` (`tools` khác `"none"` đi kèm `response_format`/`json_schema`, hoặc `tools + stream + logprobs`) kèm ví dụ `curl` và PowerShell chạy được ngay.
- **`T-403`** (`WS-1`, `ROLE-LEAD`): Biên soạn tài liệu vận hành gốc `README.md`
  - `T-403.1`: Viết hướng dẫn vận hành hằng ngày (`start-session.ps1`, `stop-session.ps1`, `smoke-test.ps1`), sơ đồ kiến trúc và bảng phân bổ tài nguyên thực đo.
  - `T-403.2`: Tài liệu hóa bảng mã thoát chuẩn (`0`, `10` đến `14`), sổ tay chẩn đoán lỗi qua `journalctl -u local-ai@agent` và quy trình nâng cấp/rollback runtime hoặc model bằng symlink nguyên tử.
- **`T-404`** (`WS-6`, `ROLE-AGY` phối hợp `ROLE-QA` và `ROLE-SEC`): Tích hợp thực tế trên Antigravity IDE `v2.8.0` và nghiệm thu Cổng `G5`
  - `T-404.1`: Hợp nhất nhánh tài liệu Pha 4 (`IC-4`), cấu hình extension OpenVSX tham chiếu bên trong Antigravity IDE `v2.8.0` theo đúng `openvsx-setup.md` và `keybindings.sample.json`.
  - `T-404.2`: Thực thi kịch bản kiểm chứng đầu cuối: yêu cầu `local-coder-agent` đọc nhiều tệp trong một thư mục thử nghiệm tạm thời, sinh bản vá code qua tool JSON và kiểm tra nút hủy giữa chừng ngay trên giao diện IDE.
  - `T-404.3`: `ROLE-SEC` chụp bảng kết nối mạng (`Get-NetTCPConnection -LocalPort 9931` và `ss -tnp`) trong suốt phiên tương tác, xác nhận 100% gói tin chỉ đi trên `127.0.0.1:9931` và lưu biên bản `.audit/verification-g5.log`.

---

### Pha `P5`: Kiểm chứng độc lập toàn trình (`09. Independent Verification`) và trình duyệt Release Approval (`M5`)

#### Epic `E10`: Thẩm định độc lập Build/Tests, Hiệu năng, Hồi quy và Bảo mật trước `Human Gate 2` (`WS-1`, `WS-6`)
- **`T-501`** (`WS-6`, `ROLE-SEC`): Kiểm toán bảo mật độc lập toàn hệ thống trước phát hành
  - `T-501.1`: Quét toàn bộ lịch sử Git, cây mã nguồn và log `journald` bảo đảm không rò rỉ nội dung `/etc/local-ai/api.key` hoặc token của dịch vụ khác.
  - `T-501.2`: Kiểm chứng lại đủ 5 lớp phòng vệ mục 4.1 và bảng quyền octal mục 4.2 của RFC, xác nhận `ps aux` không lộ khóa dòng lệnh và ghi báo cáo `.audit/security-audit-release.md`.
- **`T-502`** (`WS-6`, `ROLE-QA`): Kiểm thử hồi quy Cold-Start, tính lũy đẳng và quy trình Rollback
  - `T-502.1`: Thực hiện kiểm thử Cold-Start từ trạng thái WSL2 vừa khởi động lại: chạy liên tiếp các lệnh `--check` và cài đặt lũy đẳng (`sanitize-wsl.sh --check`, `install-runtime.sh`, `fetch-model.sh`, `deploy-service.sh`), xác nhận mọi lệnh thoát `0` không ghi đè `api.key`.
  - `T-502.2`: Kiểm chứng thao tác Rollback symlink nguyên tử trên một bản trỏ thử nghiệm rồi khôi phục lại trạng thái chính thức, tiếp nối bằng chu trình đầy đủ `start-session.ps1` -> `smoke-test.ps1` -> `stop-session.ps1`.
  - `T-502.3`: Lập báo cáo tổng hợp `.audit/independent-verification-report.md` kèm toàn bộ số đo thực tế và mã thoát.
- **`T-503`** (`WS-1`, `ROLE-LEAD`): Đối chiếu nhật ký quyết định và trình duyệt **Human Gate 2 (`10. Release Approval`)**
  - `T-503.1`: Thực hiện rà soát chéo nhật ký `.audit/decisions.tsv` bằng subagent khác họ mô hình theo quy trình `show-me-your-work`.
  - `T-503.2`: Cập nhật toàn bộ bảng tiến độ trong `IMPLEMENTATION_STATUS.md`, kiểm tra `git status` và `git diff` sạch tuyệt đối, dừng chờ chủ dự án phê duyệt phát hành tại `10. Release Approval`.
