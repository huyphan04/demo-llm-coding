# Kế hoạch triển khai chi tiết (Implementation Plan): Local AI System (v1)

**Mục tiêu.** Chuyển hóa bản thiết kế đã được chủ dự án phê duyệt tại [architecture_rfc.md](file:///C:/Users/huyquoc/.gemini/antigravity/brain/d15666ae-e530-45cc-8353-1c9e867a9f54/architecture_rfc.md) (`ADR-001` đến `ADR-007`) và [interrogation_decisions.md](file:///C:/Users/huyquoc/.gemini/antigravity/brain/d15666ae-e530-45cc-8353-1c9e867a9f54/interrogation_decisions.md) (`DR-01` đến `DR-11`) thành kế hoạch thực thi có thứ tự phụ thuộc chặt chẽ, phân quyền Agent không đụng độ tệp, có cổng kiểm chứng độc lập và quy trình khôi phục đầy đủ.

**Vị trí trong vòng đời dự án.** Giai đoạn `07. Implementation Planning` (sau khi vượt qua `06. Architecture Approval - Human Gate 1` và dừng chờ phê duyệt trước khi bước vào `08. Implementation`).

---

## 1. Đường cơ sở kiến trúc và các quyết định kỹ thuật thường nhật đã giải quyết

### 1.1 Bảo toàn tuyệt đối Kiến trúc và ADR đã phê duyệt
Kế hoạch giữ nguyên 100% các quyết định đã khóa tại [architecture_rfc.md](file:///C:/Users/huyquoc/.gemini/antigravity/brain/d15666ae-e530-45cc-8353-1c9e867a9f54/architecture_rfc.md) mà không thay đổi ngầm bất kỳ chi tiết nào:
- **ADR-001:** Phơi bày trực tiếp `llama-server` trên `127.0.0.1:9931`, loại bỏ hoàn toàn Docker, reverse proxy, `llama-swap`, DB và RAG.
- **ADR-002:** Phạm vi v1 chỉ phục vụ Agent và Chat trên cổng `9931` qua `local-ai@agent.service`; giữ sẵn mẫu `local-ai@.service` và `fim.env.example` cho v1.1 trên cổng `9932`.
- **ADR-003:** Khóa cứng 100% GPU (`--fit off -ngl 999 -np 1 -fa on -ctk q8_0 -ctv q8_0 --cache-ram 4096`) kết hợp `preflight.sh` fail-closed.
- **ADR-004:** Đóng gói bằng gói prebuilt `llama-b12864-bin-ubuntu-cuda-13.5-x64.tar.gz` và `cudart` ghim SHA-256 tại `/opt/local-ai/releases/b12864`, lưu trọng số GGUF mang giấy phép `Apache-2.0`/`MIT` tại `/var/lib/local-ai/models` trên `ext4`.
- **ADR-005:** Chuẩn hóa kết nối IPv4 `http://127.0.0.1:9931/v1` (cấm dùng `localhost`), làm sạch `.wslconfig` và vô hiệu hóa `snap.ollama.listener.service`, `cloudflared.service`, `ssh.socket`, giữ nguyên `postgresql@18-main`, `redis-server` và blob Ollama cũ.
- **ADR-006:** Vận hành theo phiên làm việc (`On-Demand`) qua `start-session.ps1` và `stop-session.ps1`.
- **ADR-007:** Tích hợp không xâm lấn vào Antigravity IDE `v2.8.0` qua extension kho OpenVSX với alias cố định `local-coder-agent` và bộ gỡ xung đột phím tắt.

### 1.2 Tám chi tiết triển khai thường nhật đã được giải quyết độc lập (`RTD-01` đến `RTD-08`)
Qua rà soát chi tiết từng chữ ký mô-đun trong RFC, **không có quyết định kiến trúc nào bị bất khả thi** (`0` Architecture Change Request ở hiện tại). Tám chi tiết kỹ thuật cấp thực thi dưới đây đã được chốt sẵn để các Agent viết mã không phải suy đoán:

| Mã | Vấn đề thực thi phát hiện từ RFC | Quyết định kỹ thuật đã chốt |
| :--- | :--- | :--- |
| `RTD-01` | Cấu trúc thư mục bên trong gói `.tar.gz` của `llama.cpp` có thể lồng thư mục con và thiếu công cụ `jq` trên Ubuntu 26.04 tối giản | Dùng `python3` chuẩn của Ubuntu 26.04 để đọc JSON manifest; giải nén vào thư mục staging, gom `llama-server`, `llama-bench`, `llama-cli` và `*.so*` (giữ symlink bằng `cp -a`) về gốc `/opt/local-ai/releases/b12864/`, chạy `ldd` xác nhận 0 dòng `not found` trước khi đổi symlink `/opt/local-ai/current`. |
| `RTD-02` | Quyền `0640 root:local-ai` trên `/etc/local-ai/api.key` chặn user thường đọc trực tiếp khi chạy `smoke-test.ps1` hoặc nạp khóa vào IDE | `smoke-test.ps1` đọc khóa trực tiếp vào biến bộ nhớ qua `wsl.exe -d Ubuntu -u root -- cat /etc/local-ai/api.key` (cấm ghi ra đĩa Windows, cấm in ra màn hình). Với Antigravity IDE, cung cấp lệnh một dòng chép khóa vào clipboard để dán vào `SecretStorage` (mã hóa DPAPI) rồi xóa ngay clipboard. |
| `RTD-03` | `local-ai@.service` gọi `ExecStartPre=/opt/local-ai/scripts/preflight.sh %i` dưới chế độ `ProtectSystem=strict` | Bổ sung vào `deploy-service.sh` bước sao chép nguyên tử `scripts/wsl/preflight.sh` sang `/opt/local-ai/scripts/preflight.sh` với quyền `0755 root:root` trên phân vùng `ext4` để tiến trình dịch vụ không phụ thuộc ổ `/mnt/f` và ngăn user thường sửa mã tiền kiểm. |
| `RTD-04` | Nguy cơ lỗi ký tự `\r\n` (`CRLF`) khi soạn thảo tệp `.sh`, `.env`, `.service` trên Windows `f:\huy\demo-llm-coding` | Bổ sung tệp `.gitattributes` tại gốc kho mã khóa cứng `eol=lf` cho `*.sh`, `*.service`, `*.env`, `*.json` và `eol=crlf` cho `*.ps1`, đồng thời kiểm tra từ chối byte `\r` với mã thoát `12` ngay trong `preflight.sh` và `deploy-service.sh`. |
| `RTD-05` | `models.lock.json` lưu `hf_repo`, `hf_revision` và `download_path` thay vì URL đầy đủ | `fetch-model.sh` dựng URL cố định theo commit `https://huggingface.co/${hf_repo}/resolve/${hf_revision}/${download_path}?download=true`, tải tiếp nối qua `curl -C -` vào `<filename>.part`, kiểm tra khớp cả `size_bytes` lẫn `sha256sum` trước khi `mv -f` nguyên tử. |
| `RTD-06` | Yêu cầu xuất cấu hình đối chiếu `cloudflared.service` trước khi tắt mà không được làm lộ token nhạy cảm | `sanitize-wsl.sh --apply` ghi trạng thái `is-enabled`/`is-active` và danh sách địa chỉ đích nội bộ (đã lọc bỏ mọi tham số `--token` và tệp credential) vào `/var/backups/local-ai/wsl-services-state.json` với quyền `0600 root:root`. |
| `RTD-07` | Nơi lưu PID tiến trình giữ phiên nền nếu cổng `G1` cho thấy Windows 10 vẫn tự tắt WSL2 | Lưu tệp PID tại `$env:LOCALAPPDATA\local-ai\session-agent.pid` (nằm ngoài kho Git), điều khiển bởi biến cấu hình rõ ràng trong `start-session.ps1` và dọn sạch tự động trong `stop-session.ps1`. |
| `RTD-08` | Phép thử vượt ngưỡng VRAM ở cổng `G2` có nguy cơ làm đơ `dwm.exe` nếu cấp phát quá lớn không giới hạn | Thực hiện phép đo 2 bước có giới hạn `timeout 30s`: dùng `libcuda.so.1` (`cuMemAlloc_v2`) tăng từng nấc `512 MiB` kết hợp theo dõi bộ đếm Windows `\GPU Adapter Memory(*)\Shared Usage` để xác định chính xác ngưỡng tràn mà không làm treo màn hình máy chủ. |

### 1.3 Giao thức Yêu cầu Thay đổi Kiến trúc (ACR Trigger Protocol)
Trong quá trình chạy giai đoạn `08. Implementation`, nếu rơi vào một trong hai tình huống sau, `ROLE-LEAD` bắt buộc **dừng ngay pha hiện tại và đệ trình văn bản Architecture Change Request (`ACR`)** chờ chủ dự án duyệt, tuyệt đối không tự ý sửa thiết kế:
1. Tại cổng `G3` (`T-206`), ứng viên chiến thắng bắt buộc cần thêm cờ dòng lệnh ngoài danh sách đã khóa trong `systemd/local-ai@.service` mục 3.4 RFC (ví dụ cờ `--draft-mtp` cho bản MTP hoặc cờ giới hạn ngân sách suy luận).
2. Tại cổng `G2` và `G3`, mức VRAM trống thực tế trên máy chủ sụt thấp bất thường khiến cả hai ứng viên ở ngữ cảnh `32768` vượt trần an toàn hoặc không đạt `tg128 >= 25 tok/s`, buộc phải hạ `LOCAL_AI_CTX_SIZE` xuống dưới `24576` hoặc đổi ứng viên ngoài `manifest/models.lock.json`.

---

## 2. Lộ trình triển khai 5 Pha và Cổng chất lượng (Quality Gates)

Một pha không bao giờ được đánh dấu hoàn thành chỉ dựa trên báo cáo của Agent thực thi. Mỗi pha dưới đây đều khóa cứng điều kiện đầu vào, sản phẩm bàn giao, tiêu chí chấp nhận, kiểm chứng độc lập và điều kiện thoát:

### Pha `P1`: Khởi tạo khung mã nguồn, vệ sinh môi trường WSL2, cài đặt Runtime và Cổng `G1`, `G2` (`M1`)
- **Entry criteria:** Bản Kế hoạch Triển khai (`07. Implementation Planning`) được chủ dự án phê duyệt tường minh; `git status` tại `f:\huy\demo-llm-coding` sạch.
- **Expected deliverables:** `.gitignore`, `.gitattributes`, `manifest/runtime.lock.json`, `manifest/models.lock.json`, `scripts/windows/update-wslconfig.ps1`, `scripts/wsl/sanitize-wsl.sh`, `scripts/wsl/install-runtime.sh`, `tests/wsl/test-phase1-offline.sh`, cây cài đặt `/opt/local-ai/releases/b12864` và các biên bản `.audit/security-audit-phase1.md`, `.audit/verification-g1.log`, `.audit/verification-g2.log`.
- **Acceptance criteria:** Cổng `IC-1` đạt 100% unit test ngoại tuyến; `.wslconfig` không còn cảnh báo `Mirrored`/`firewall`; `sanitize-wsl.sh --check` thoát `0`; `postgresql` và `redis` vẫn chạy bình thường; `/opt/local-ai/current/llama-bench --list-devices` nhận diện `RTX 3060`; chốt xong hai thông số thực nghiệm `DR-11a` (`G1`) và `DR-11b` (`G2`).
- **Independent verification:** `ROLE-QA` trực tiếp chạy `test-phase1-offline.sh` cùng hai phép đo `G1`, `G2`; `ROLE-SEC` độc lập kiểm tra bảng socket `ss -tulpn` và `Get-NetTCPConnection` sau `T-108`.
- **Exit criteria:** Biên bản `security-audit-phase1.md`, `verification-g1.log` và `verification-g2.log` đều ghi nhận `PASS` kèm dữ liệu đo thật trong `.audit/decisions.tsv`.

### Pha `P2`: Tải trọng số GGUF, Benchmark đối kháng Model và Cổng `G3` (`M2`)
- **Entry criteria:** Pha `P1` đã đạt toàn bộ tiêu chí thoát; ngưỡng sàn VRAM từ cổng `G2` đã được ghi nhận.
- **Expected deliverables:** `scripts/wsl/fetch-model.sh`, `profiles/agent.env`, `profiles/fim.env.example`, `scripts/wsl/benchmark.sh`, `tests/wsl/test-phase2-offline.sh`, các tệp `.gguf` đã xác thực tại `/var/lib/local-ai/models/`, symlink `active-agent.gguf` và báo cáo đối kháng `.audit/g3-benchmark-report.md`.
- **Acceptance criteria:** Cổng `IC-2` xanh 100%; các tệp GGUF khớp tuyệt đối `sha256` trong `models.lock.json`; model được chọn tại cổng `G3` (`DR-10`) đạt trung vị `tg128 >= 25.0 tok/s` ở ngữ cảnh `32k`, đạt `100%` JSON hợp lệ trên cả 5 bài gọi tool sửa nhiều tệp (0 rò thẻ `<think>`), tổng VRAM tĩnh `<= 10.0 GiB` và mức tăng `Shared GPU Memory < 64 MiB`.
- **Independent verification:** `ROLE-QA` chạy độc lập `test-phase2-offline.sh` và kiểm định toàn bộ dữ liệu thô `.audit/g3-benchmark-raw.json` theo đủ 7 câu hỏi của `benchmark-checklist` (số lượt lặp `>= 5`, khoảng biến thiên, đếm lỗi và giới hạn băng thông vật lý).
- **Exit criteria:** `DR-10` được khóa chính thức trong `.audit/decisions.tsv`, `active-agent.gguf` trỏ vào model thắng cuộc và `profiles/agent.env` khóa giá trị cuối của `LOCAL_AI_MIN_FREE_VRAM_MIB`.

### Pha `P3`: Đóng gói dịch vụ `systemd`, điều khiển phiên On-Demand và Cổng `G4` (`M3`)
- **Entry criteria:** Pha `P2` đã đạt toàn bộ tiêu chí thoát; model chính thức đã kích hoạt tại `/var/lib/local-ai/models/active-agent.gguf`.
- **Expected deliverables:** `scripts/wsl/preflight.sh`, `systemd/local-ai@.service`, `scripts/wsl/deploy-service.sh`, `scripts/windows/start-session.ps1`, `scripts/windows/stop-session.ps1`, `scripts/windows/smoke-test.ps1`, `tests/wsl/test-preflight-offline.sh`, `tests/windows/test-session-scripts.ps1`, dịch vụ đang cài đặt trên WSL2 và biên bản `.audit/verification-g4.log`.
- **Acceptance criteria:** Cổng `IC-3` đạt 100% trên mọi mã thoát `0`, `10` đến `14`; quyền tệp trong `/etc/local-ai/` đạt chuẩn `0750`/`0640`; `smoke-test.ps1` thoát `0` chứng minh chỉ mở `127.0.0.1:9931`, không khóa bị chặn `401`, có khóa nhận stream từ `local-coder-agent`, hủy luồng SSE dừng giải mã trong `< 500 ms` (`DR-11c`) và `stop-session.ps1` thu hồi 100% VRAM của tiến trình.
- **Independent verification:** `ROLE-QA` trực tiếp vận hành `smoke-test.ps1` và ca kiểm thử âm tính; `ROLE-SEC` kiểm tra độc lập header CORS, user chạy tiến trình (`local-ai`) và bảng socket Windows/Linux.
- **Exit criteria:** Biên bản `.audit/verification-g4.log` đạt `PASS` trên cả 4 hạng mục và dịch vụ dừng sạch trả lại toàn bộ VRAM.

### Pha `P4`: Tích hợp Antigravity IDE, đặc tả Client Contract và Cổng `G5` (`M4`)
- **Entry criteria:** Pha `P3` đã đạt toàn bộ tiêu chí thoát (`G4` xanh).
- **Expected deliverables:** `clients/antigravity/openvsx-setup.md`, `clients/antigravity/keybindings.sample.json`, `clients/generic-openai/client-contract.md`, `README.md` và biên bản nghiệm thu đầu cuối `.audit/verification-g5.log`.
- **Acceptance criteria:** Cổng `IC-4` xác nhận JSON phím tắt hợp lệ và tài liệu không sai lệch đường dẫn; extension OpenVSX bên trong Antigravity IDE `v2.8.0` kết nối thành công tới `http://127.0.0.1:9931/v1`, thực hiện trọn vẹn một tác vụ đọc và tạo bản vá sửa nhiều tệp, nút hủy trên UI hoạt động tức thì, không đụng độ phím tắt gốc và không phát sinh kết nối mạng ngoài `127.0.0.1`.
- **Independent verification:** `ROLE-QA` thực nghiệm trực tiếp kịch bản người dùng trên Antigravity IDE theo đúng tài liệu hướng dẫn; `ROLE-SEC` ghi nhận bảng kết nối mạng trực tiếp trong lúc chạy tác vụ.
- **Exit criteria:** Cổng `G5` đạt `PASS`, toàn bộ cây thư mục mục 5.5 của RFC đã hiện diện đầy đủ trong `f:\huy\demo-llm-coding`.

### Pha `P5`: Kiểm chứng độc lập toàn trình (`09. Independent Verification`) và chuẩn bị `Human Gate 2` (`M5`)
- **Entry criteria:** Pha `P4` hoàn tất (`G5` xanh); toàn bộ mã nguồn và tài liệu v1 đã đóng băng tính năng.
- **Expected deliverables:** `.audit/security-audit-release.md`, `.audit/independent-verification-report.md`, bản đối chiếu `.audit/decisions.tsv` và `IMPLEMENTATION_STATUS.md` cập nhật trạng thái cuối.
- **Acceptance criteria:** 0 lỗ hổng bảo mật hoặc lộ khóa bí mật trong Git và `journald`; vượt qua 100% bài kiểm thử Cold-Start sau `wsl --shutdown`, tính lũy đẳng khi chạy lặp lại toàn bộ script và bài thử đổi/khôi phục symlink nguyên tử; hoàn tất rà soát chéo nhật ký quyết định trên subagent độc lập.
- **Independent verification:** Thực hiện hoàn toàn bởi `ROLE-SEC`, `ROLE-QA` và một subagent kiểm định chéo nhật ký không tham gia viết mã.
- **Exit criteria:** Cổng `V-FINAL` xanh, dự án dừng lại trình chủ dự án phê duyệt tại **Human Gate 2 (`10. Release Approval`)**.

---

## 3. Quy trình khôi phục và hoàn tác an toàn (Rollback & Recovery Procedures)

Mọi bước thay đổi trạng thái hệ thống trong kế hoạch đều được thiết kế khả nghịch 100% với lệnh hoàn tác cụ thể:

| Thành phần thay đổi | Rủi ro sự cố | Quy trình Rollback cụ thể (Khôi phục dưới 60 giây) |
| :--- | :--- | :--- |
| **`C:\Users\huyquoc\.wslconfig`** (`T-108`) | Cờ cấu hình làm WSL2 phát sinh lỗi khởi động ngoài dự kiến | Chép đè bản sao lưu `Copy-Item "C:\Users\huyquoc\.wslconfig.bak.<timestamp>" "C:\Users\huyquoc\.wslconfig" -Force`, sau đó chạy `wsl.exe --shutdown` và chờ 10 giây. |
| **Dịch vụ nền WSL2 (`DR-08`)** (`T-108`) | Chủ dự án cần bật lại `cloudflared`, `ssh.socket` hoặc `snap.ollama` | Đọc trạng thái gốc trong `/var/backups/local-ai/wsl-services-state.json`, chạy `systemctl unmask snap.ollama.listener.service` và `systemctl enable --now <unit>` tương ứng. |
| **Runtime `/opt/local-ai`** (`T-109`) | Bản dựng mới lỗi thư viện hoặc suy giảm hiệu năng | Các bản giải nén nằm tách biệt tại `/opt/local-ai/releases/<tag>`; đổi nguyên tử symlink `ln -sfn /opt/local-ai/releases/<previous_tag> /opt/local-ai/current` và khởi động lại `local-ai@agent.service`. Để gỡ bỏ hoàn toàn: `rm -rf /opt/local-ai`. |
| **Trọng số GGUF** (`T-205`, `T-206`) | Đứt mạng khi đang tải hoặc cần quay về model trước đó | Mọi lượt tải dở chỉ nằm ở tệp `<filename>.part`, không bao giờ ghi đè tệp `.gguf` đang chạy; xóa `rm -f /var/lib/local-ai/models/*.part`. Đổi lại model cũ bằng `ln -sfn /var/lib/local-ai/models/<old>.gguf /var/lib/local-ai/models/active-agent.gguf`. |
| **Dịch vụ `local-ai@agent.service`** (`T-305`) | Lỗi cấu hình unit hoặc muốn gỡ sạch dịch vụ khỏi WSL2 | Chạy `systemctl stop local-ai@agent.service`, xóa `/etc/systemd/system/local-ai@.service`, chạy `systemctl daemon-reload` và xóa `/etc/local-ai` nếu muốn hủy toàn bộ cấu hình dịch vụ. |
| **Phím tắt Antigravity IDE** (`T-404`) | Ánh xạ phím mới không thuận tay người dùng | Khôi phục bản sao lưu tệp `keybindings.json` của người dùng hoặc gỡ các mục ánh xạ đã thêm và tắt extension OpenVSX mà không ảnh hưởng nhân Antigravity IDE. |

---

## 4. Quản trị rủi ro và các quyết định thực nghiệm đang mở

| Mã | Hạng mục rủi ro / Quyết định mở | Mức độ | Cổng đóng quyết định | Phương án kiểm soát trong kế hoạch |
| :--- | :--- | :--- | :--- | :--- |
| `DR-10` | Lựa chọn cuối cùng giữa `Qwen3.5-9B Q6_K` và `Mellum2.1-12B-A2.5B` (`Q4_K_M` / `MTP`) | Trung bình | Cổng `G3` (`T-206`) | Đo đối kháng 5 lượt lặp cả tốc độ `tok/s` ở 32k lẫn tỷ lệ vượt qua 5 bài gọi tool JSON đa tệp thực tế trước khi khóa `active-agent.gguf`. |
| `DR-11a` | Máy ảo WSL2 tự tắt sau 15 giây đóng terminal trên Windows 10 `19045.6466` | Trung bình | Cổng `G1` (`T-110`) | Đo thực nghiệm 95 giây không chạm `wsl.exe`; chuẩn bị sẵn nhánh giữ phiên nền ẩn (`RTD-07`) trong `start-session.ps1` nếu `instanceIdleTimeout=-1` bị Windows 10 bỏ qua. |
| `DR-11b` | WDDM âm thầm đẩy bộ nhớ qua `/dev/dxg` sang `DDR3-1600` gây tụt tốc độ nặng | Cao | Cổng `G2` (`T-111`) | Đo trực tiếp bộ đếm `Shared Usage` của Windows trong `T-111` (`RTD-08`) và khóa trần cứng `LOCAL_AI_MIN_FREE_VRAM_MIB` trong `preflight.sh` để từ chối chạy ngay từ đầu nếu thiếu VRAM. |
| `DR-11c` | Trễ truyền tín hiệu ngắt TCP hủy luồng SSE qua `wslrelay.exe` | Thấp | Cổng `G4` (`T-306`) | Kiểm tra tự động bằng `CancellationTokenSource` trong `smoke-test.ps1` và đo trực tiếp dấu thời gian giải phóng slot `< 500 ms`. |
| `RISK-DISK` | Tệp `ext4.vhdx` trên ổ NVMe `C:` phình dung lượng khi tải nhiều model thử nghiệm | Thấp | `T-205` và sau `G3` | Chỉ tải tối đa 2 ứng viên chính (`~15.5 GB` trên nền `149.04 GiB` trống của `C:`); hướng dẫn rõ lệnh thu gọn `Optimize-VHD` hoặc `diskpart compact vdisk` trong `README.md` nếu người dùng xóa bớt model sau PoC. |

---

## 5. Ước tính thời lượng các Cột mốc (Estimated Milestones)

Thời lượng thực thi dự kiến sau khi chủ dự án phê duyệt kế hoạch (tính trên đường truyền mạng phổ thông `100` đến `300 Mbps`):

| Cột mốc | Pha tương ứng | Khối lượng công việc | Thời gian ước tính |
| :--- | :--- | :--- | :--- |
| **`M1`** | Pha `P1` (`T-101` đến `T-111`) | 11 Task (2 đợt song song + vệ sinh WSL2 + cài runtime + cổng `G1`, `G2`) | `~2.0` đến `2.5 giờ` |
| **`M2`** | Pha `P2` (`T-201` đến `T-206`) | 6 Task (công cụ tải & benchmark + tải ~15.5 GB GGUF + đối kháng cổng `G3`) | `~2.0` đến `3.0 giờ` |
| **`M3`** | Pha `P3` (`T-301` đến `T-306`) | 6 Task (đợt song song 4 nhánh `systemd`/PowerShell/QA + triển khai + cổng `G4`) | `~1.5` đến `2.0 giờ` |
| **`M4`** | Pha `P4` (`T-401` đến `T-404`) | 4 Task (đợt song song 3 nhánh tài liệu/phím tắt + tích hợp E2E Antigravity `G5`) | `~1.0` đến `1.5 giờ` |
| **`M5`** | Pha `P5` (`T-501` đến `T-503`) | 3 Task (kiểm toán bảo mật độc lập + Cold-Start/Rollback + đối chiếu quyết định) | `~1.0` đến `1.5 giờ` |
| **Tổng cộng** | **Toàn bộ v1 (`P1` đến `P5`)** | **30 Task / 92 Subtask / 4 Điểm tích hợp / 6 Cổng kiểm chứng** | **`~7.5` đến `10.5 giờ`** |
