# Chiến lược kiểm thử và đảm bảo chất lượng (Test Strategy): Local AI System

**Mục tiêu.** Thiết lập hệ thống kiểm chứng đa tầng cho dự án **Local AI System**, bảo đảm mọi script vận hành, đơn vị dịch vụ `systemd`, ranh giới bảo mật mạng loopback, hiệu năng GPU RTX 3060 và luồng tích hợp Antigravity IDE đều được chứng minh bằng thực thi thực tế thay vì báo cáo tự nhận (`principle-prove-it-works` và `principle-test-behavior-not-implementation`).

---

## 1. Triết lý và phân tầng kiểm thử (4 Tầng kiểm chứng)

Một pha hoặc một PR chỉ được công nhận hoàn tất khi vượt qua đồng thời các tầng kiểm tra áp dụng cho nó:

| Tầng kiểm thử | Môi trường chạy | Tốc độ | Mục tiêu chứng minh | Công cụ & Tệp thực thi |
| :--- | :--- | :--- | :--- | :--- |
| **Tầng 1: Tĩnh & Lược đồ (Static & Schema)** | Ngoại tuyến (Worktree) | `< 5 giây` | Không có lỗi cú pháp Bash/PowerShell, không dính ký tự `\r` trong tệp Linux, JSON/INI đúng lược đồ và khớp SHA-256 độ dài 64 ký tự hex. | `bash -n`, PowerShell `[System.Management.Automation.Language.Parser]`, `python3 -m json.tool`, `git check-attr`. |
| **Tầng 2: Đơn vị biên ngoại tuyến (Offline Boundary Unit)** | Ngoại tuyến (Mock CLI & tệp tạm) | `< 15 giây` | Toàn bộ 6 mã thoát chuẩn (`0`, `10`, `11`, `12`, `13`, `14`), cơ chế xóa tệp `.part` khi lỗi và tính lũy đẳng hoạt động chính xác mà không chạm hệ thống thật. | `tests/wsl/test-phase1-offline.sh`, `tests/wsl/test-phase2-offline.sh`, `tests/wsl/test-preflight-offline.sh`, `tests/windows/test-session-scripts.ps1`. |
| **Tầng 3: Thực nghiệm phần cứng & Cổng định lượng (`G1` đến `G4`)** | Trực tiếp trên Windows 10 + WSL2 + RTX 3060 | `1` đến `45 phút` | Chứng minh hành vi thật của WSL2 idle 90s (`G1`), biên OOM `/dev/dxg` (`G2`), tốc độ `tok/s` và gọi tool JSON (`G3`), cô lập IPv4 `127.0.0.1:9931`, khóa `401`, hủy SSE `< 500 ms` và thu hồi VRAM (`G4`). | `scripts/wsl/benchmark.sh`, `scripts/windows/smoke-test.ps1` và các biên bản `.audit/verification-g1..g4.log`. |
| **Tầng 4: Tích hợp đầu cuối IDE & Hồi quy phát hành (`G5`, `V-FINAL`)** | Antigravity IDE `v2.8.0` + Cold-Start toàn hệ thống | `20` đến `30 phút` | Chứng minh luồng sửa code nhiều tệp từ extension OpenVSX qua `wslrelay.exe` xuống `llama-server`, không rò rỉ kết nối ra ngoài `127.0.0.1` và khả năng khôi phục sạch sau khi khởi động lại WSL2. | Kịch bản E2E `G5`, kiểm toán `ROLE-SEC` (`.audit/security-audit-release.md`) và kiểm thử hồi quy `T-502`. |

---

## 2. Ma trận kiểm thử bảng mã thoát chuẩn hóa (Typed Exit Code Matrix)

Mọi bài kiểm thử ở Tầng 2 bắt buộc ép từng script đi qua cả nhánh thành công lẫn nhánh thất bại bằng dữ liệu đầu vào cụ thể và kiểm tra giá trị `$?` / `$LASTEXITCODE`:

| Mã thoát | Ý nghĩa hợp đồng (Mục 3.2 RFC) | Ca kiểm thử bắt buộc phải dựng (Fault Injection) | Script bị kiểm tra |
| :--- | :--- | :--- | :--- |
| `0` | Đạt trạng thái đích và xác minh thành công | Chạy lần đầu đạt đích, sau đó chạy lặp lại lần hai liên tiếp để chứng minh tính lũy đẳng không ghi thừa. | Toàn bộ 9 script trong `scripts/wsl/` và `scripts/windows/`. |
| `10` | Thiếu GPU, thiếu `/dev/dxg` hoặc thiếu VRAM / dung lượng đĩa | Mock `nvidia-smi` trả `memory.free = 6500` (`< 9200`); ẩn đường dẫn `/dev/dxg` giả lập; ép ngưỡng dung lượng trống ổ đĩa cao hơn thực tế. | `preflight.sh`, `fetch-model.sh`, `install-runtime.sh`. |
| `11` | Vi phạm cô lập mạng hoặc xung đột daemon | Đặt `LOCAL_AI_HOST=0.0.0.0` trong `.env` tạm; mở một socket tạm chiếm cổng; mock `systemctl is-active cloudflared.service` trả `active`; truyền `.wslconfig` tạm chứa `firewall=false`. | `preflight.sh`, `sanitize-wsl.sh`, `update-wslconfig.ps1`, `smoke-test.ps1`. |
| `12` | Sai mã băm `sha256`, lỗi lược đồ, chứa `\r` hoặc giấy phép cấm | Sửa 1 ký tự trong `sha256` của gói tạm; truyền model có `license: "MNPL-0.1"`; chèn ký tự `\r` hoặc đặt `LOCAL_AI_CACHE_TYPE_V=q4_0` lệch `K=q8_0`. | `install-runtime.sh`, `fetch-model.sh`, `preflight.sh`, `update-wslconfig.ps1`. |
| `13` | Quá thời gian chờ sẵn sàng `/health` | Dựng HTTP listener giả trả `503 Service Unavailable` liên tục trên cổng thử nghiệm với `-TimeoutSec 3`. | `start-session.ps1`, `smoke-test.ps1`. |
| `14` | Thiếu tệp cấu hình, thiếu quyền `root` hoặc không đọc được `api.key` | Gọi `--apply` từ user thường; trỏ `LOCAL_AI_API_KEY_FILE` tới tệp không tồn tại, quyền `0000`, hoặc khóa ngắn dưới 32 ký tự. | `preflight.sh`, `deploy-service.sh`, `sanitize-wsl.sh`, `install-runtime.sh`. |

---

## 3. Đặc tả kiểm chứng định lượng tại 5 Cổng nghiệm thu (`G1` đến `G5`)

### 3.1 Cổng `G1`: Vòng đời nhàn rỗi WSL2 trên Windows 10 (`T-110`)
- **Mục tiêu đo:** Xác nhận thực tế hiệu lực của `[general] instanceIdleTimeout=-1` và `[wsl2] vmIdleTimeout=-1` trên Windows 10 `19045.6466` + `WSL 3.0.5.0`.
- **Quy trình thực thi:** Khởi chạy `systemd-run --unit=local-ai-g1-probe /bin/sleep 300`, xác nhận `Get-Process wsl*` không còn phiên shell mở, ngủ 95 giây trên PowerShell không gọi bất kỳ lệnh `wsl.exe` nào, sau đó kiểm tra trạng thái unit.
- **Vị từ đạt (Pass Predicate):** Ghi nhận kết quả xác định (không mập mờ) kèm dấu thời gian vào `.audit/verification-g1.log` và chốt giá trị cấu hình `KeepAliveMode` tương ứng trước khi viết `start-session.ps1`.

### 3.2 Cổng `G2`: Biên cấp phát VRAM `/dev/dxg` trên WDDM Driver `621.40` (`T-111`)
- **Mục tiêu đo:** Xác định cơ chế phản ứng của `/dev/dxg` khi cấp phát vượt VRAM vật lý khả dụng và khóa biên an toàn `LOCAL_AI_MIN_FREE_VRAM_MIB`.
- **Quy trình thực thi:** Thu thập nền `nvidia-smi.exe` và bộ đếm Windows `\GPU Adapter Memory(*)\Dedicated Usage` cùng `\GPU Adapter Memory(*)\Shared Usage` khi mở Antigravity IDE và trình duyệt; chạy phép thử cấp phát bậc thang `cuMemAlloc_v2` dưới giới hạn `timeout 30s`.
- **Vị từ đạt (Pass Predicate):** Không làm treo `dwm.exe` của Windows; thu hồi 100% VRAM sau phép thử; xác định rõ hành vi (`OOM_FAIL_FAST` hay `WDDM_SYSMEM_SPILL`) và khóa công thức tính `LOCAL_AI_MIN_FREE_VRAM_MIB` bảo đảm `Shared Usage` của phiên thật luôn tăng dưới `64 MiB`.

### 3.3 Cổng `G3`: Benchmark tốc độ và độ chính xác gọi Tool JSON (`T-206`)
- **Mục tiêu đo:** Chọn model chính thức cho `local-coder-agent` (`DR-10`) tuân thủ đầy đủ 7 câu hỏi của `benchmark-checklist`.
- **Quy trình thực thi:** Chạy xen kẽ 5 lượt lặp mỗi ứng viên (`qwen3.5-9b-q6_k` và `mellum2.1-12b-thinking-q4_k_m`) với đúng cờ sản xuất (`--fit off -ngl 999 -np 1 -b 2048 -ub 512 -fa on -ctk q8_0 -ctv q8_0`) tại các độ sâu ngữ cảnh `0`, `4096`, `16384`, `31744`, kết hợp bộ 5 kịch bản gọi hàm sửa nhiều tệp qua `--jinja`.
- **Vị từ đạt (Pass Predicate):**
  1. Trung vị `tg128` tại ngữ cảnh `32k` đạt **`>= 25.0 tok/s`**.
  2. Tỷ lệ đối số JSON hợp lệ theo lược đồ trên cả 5 kịch bản đạt **`100%`** (`0` lỗi HTTP, `0` lỗi cú pháp JSON, `0` trường hợp rò thẻ `<think>` vào đối số hàm).
  3. Đỉnh VRAM tĩnh của tiến trình **`<= 10240 MiB`** (`10.0 GiB`) và mức tăng `Shared GPU Memory` **`< 64 MiB`**.
  4. Báo cáo giải thích rõ giới hạn vật lý (tỷ lệ băng thông đạt được trên `360 GB/s` GDDR6) và khoảng biến thiên giữa 5 lượt đo.

### 3.4 Cổng `G4`: Bảo mật Loopback, Khóa xác thực, Hủy SSE và Vòng đời On-Demand (`T-306`)
- **Mục tiêu đo:** Chứng minh dịch vụ `local-ai@agent.service` chạy thực tế đáp ứng trọn vẹn hợp đồng bảo mật và vận hành.
- **Quy trình thực thi:** Chạy `start-session.ps1` -> `smoke-test.ps1` -> kiểm tra âm tính -> `stop-session.ps1`.
- **Vị từ đạt (Pass Predicate):**
  1. **Cô lập IPv4 Loopback:** `Get-NetTCPConnection -LocalPort 9931 -State Listen` trên Windows chỉ có đúng địa chỉ `127.0.0.1` (không có `0.0.0.0`, không có IP LAN, không có `eth0` `172.x.x.x` trong `ss -tln`).
  2. **Xác thực & CORS:** Gọi `GET /v1/models` không kèm khóa hoặc sai khóa nhận HTTP `401`; gọi kèm `Origin: https://evil.example` không nhận được header `Access-Control-Allow-Origin: https://evil.example`; gọi đúng khóa nhận HTTP `200` chứa `"id": "local-coder-agent"`.
  3. **Hủy luồng SSE (`DR-11c`):** Gửi `POST /v1/chat/completions` (`"stream": true`, yêu cầu sinh đoạn mã dài), ngắt kết nối bằng `CancellationTokenSource` sau khi nhận 5 chunk đầu tiên; đối chiếu dấu thời gian trong `journalctl -u local-ai@agent` xác nhận vòng lặp giải mã dừng trong **`< 500 ms`** và slot `0` trên `/slots` trở về trạng thái rảnh ngay lập tức.
  4. **Thu hồi VRAM:** Sau `stop-session.ps1`, không còn tiến trình `llama-server` trong WSL2 và mức VRAM sử dụng trên `nvidia-smi.exe` quay về ngang mức nền trước phiên (sai số dao động màn hình `< 100 MiB`).

### 3.5 Cổng `G5`: Kiểm chứng tích hợp đầu cuối trên Antigravity IDE `v2.8.0` (`T-404`)
- **Mục tiêu đo:** Chứng minh trải nghiệm thực tế của người dùng bên trong Antigravity IDE.
- **Quy trình thực thi:** Cấu hình extension OpenVSX tham chiếu trỏ tới `http://127.0.0.1:9931/v1`, nạp khóa qua `SecretStorage`, áp dụng ánh xạ phím tắt mẫu, giao một bài toán đọc 2 tệp và tạo bản vá sửa lỗi trong thư mục thử nghiệm, đồng thời bấm hủy thử một yêu cầu đang chạy.
- **Vị từ đạt (Pass Predicate):** Extension nhận diện `local-coder-agent`, hiển thị luồng SSE mượt, áp dụng thành công bản vá đúng cú pháp, phím tắt không đụng độ giao diện gốc của Antigravity IDE, và ảnh chụp `Get-NetTCPConnection` trong lúc chạy chứng minh 100% kết nối của phiên chỉ đi qua `127.0.0.1:9931`.

---

## 4. Kiểm thử bảo mật và kiểm chứng độc lập Pha 5 (`09. Independent Verification`)

Trước khi mở **Human Gate 2 (`10. Release Approval`)**, hai Agent độc lập không viết mã sản xuất (`ROLE-SEC` và `ROLE-QA`) thực hiện đợt rà soát cuối:

1. **Quét bí mật và quyền hệ thống tệp (`T-501` - `ROLE-SEC`):**
   - Quét toàn bộ cây Git và lịch sử commit đảm bảo không xuất hiện chuỗi khóa hex 64 ký tự hay tệp `.key`, `.bak`.
   - Kiểm tra `stat -c "%a %U:%G %n"` trên `/etc/local-ai` (`750 root:local-ai`), `/etc/local-ai/api.key` (`640 root:local-ai`), `/etc/local-ai/agent.env` (`640 root:local-ai`), `/opt/local-ai` (`755 root:root`).
   - Kiểm tra `/proc/$(pidof llama-server)/cmdline` xác nhận khóa không nằm trên dòng lệnh mà đọc qua `--api-key-file`.
   - Kiểm tra hiệu lực của `ProtectSystem=strict`, `ProtectHome=true` và `NoNewPrivileges=true` bằng cách thử đọc `/home/huyquoc` và thử ghi vào `/opt/local-ai` dưới quyền user `local-ai` (bắt buộc bị từ chối `Permission denied` / `Read-only file system`).
2. **Hồi quy Cold-Start và tính lũy đẳng toàn trình (`T-502` - `ROLE-QA`):**
   - Thực hiện `wsl.exe --shutdown`, chờ 10 giây, chạy lại tuần tự toàn bộ chuỗi lệnh kiểm tra và triển khai lũy đẳng để chứng minh không phát sinh lỗi khi chạy lần thứ hai, mã khóa `api.key` giữ nguyên không bị xoay vòng ngoài ý muốn, sau đó chạy trọn vẹn `start-session.ps1` -> `smoke-test.ps1` -> `stop-session.ps1` đạt mã thoát `0`.
