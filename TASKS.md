# Danh mục đặc tả tác vụ chi tiết (Task Specifications): Local AI System

**Mục tiêu.** Quy định chi tiết hợp đồng thực thi cho toàn bộ 30 Task (`T-101` đến `T-503`), bảo đảm mỗi Task có đủ 13 trường bắt buộc, có thể bàn giao độc lập cho một Agent thực hiện trong giai đoạn `08. Implementation` và kiểm chứng khách quan bởi `ROLE-QA`.

**Quy ước độ phức tạp.** `S` (Nhỏ, khoảng 15 đến 30 phút), `M` (Trung bình, khoảng 30 đến 60 phút), `L` (Lớn, khoảng 60 đến 120 phút bao gồm thời gian đo kiểm phần cứng hoặc tải trọng số).

---

## Pha `P1`: Khởi tạo khung mã nguồn, vệ sinh môi trường WSL2, cài đặt Runtime và Cổng `G1`, `G2` (`M1`)

### `T-101` - Khởi tạo cấu trúc thư mục kho mã, `.gitignore` và `.gitattributes`
- **Unique task ID:** `T-101` (`Epic E1`, `Workstream WS-1`, chủ trì: `ROLE-LEAD`)
- **Objective:** Tạo cây thư mục nền của dự án tại `f:\huy\demo-llm-coding`, thiết lập quy tắc loại trừ tệp nhạy cảm/trọng số lớn và khóa chuẩn ký tự xuống dòng giữa Windows và WSL2.
- **Scope and expected outcome:** Tạo đầy đủ cấu trúc thư mục theo mục 5.5 của RFC cùng thư mục kiểm thử `tests/wsl/`, `tests/windows/`, ghi hai tệp `.gitignore` và `.gitattributes` tại gốc kho Git để các nhánh worktree sau có chung một mốc khởi điểm sạch.
- **Technical implementation details:** Chặn `*.gguf`, `*.part`, `*.key`, `*.bak*`, `*.pid`, `.audit/` trong `.gitignore`. Khai báo `* text=auto`, `*.sh text eol=lf`, `*.service text eol=lf`, `*.env text eol=lf`, `*.env.example text eol=lf`, `*.json text eol=lf`, `*.md text eol=lf` và `*.ps1 text eol=crlf` trong `.gitattributes` (`RTD-04`).
- **Input and output:** Đầu vào là mục 5.5 của [architecture_rfc.md](file:///C:/Users/huyquoc/.gemini/antigravity/brain/d15666ae-e530-45cc-8353-1c9e867a9f54/architecture_rfc.md). Đầu ra là cây thư mục rỗng đã định hình, `.gitignore` và `.gitattributes`.
- **Dependencies:** Không có (Task gốc mở đầu dự án).
- **Files or components potentially affected:** `f:\huy\demo-llm-coding\.gitignore`, `f:\huy\demo-llm-coding\.gitattributes` và các thư mục con của kho Git.
- **Required skills and tools:** Git, PowerShell, nguyên tắc `principle-foundational-thinking`.
- **Acceptance criteria:** `git check-ignore -v test.gguf api.key .audit/decisions.tsv` xác nhận cả ba mẫu đều bị chặn; `git check-attr eol -- scripts/wsl/x.sh scripts/windows/x.ps1` trả về `lf` cho `.sh` và `crlf` cho `.ps1`.
- **Test requirements:** Chạy `git check-ignore` và `git check-attr` trực tiếp tại gốc kho mã.
- **Definition of Done:** Tệp được tạo đúng chuẩn mã hóa UTF-8 không BOM, vượt qua kiểm tra `git check-ignore` và `git check-attr`, sẵn sàng làm nhánh gốc cho `Wave 1.1`.
- **Estimated complexity:** `S` (15 phút).
- **Parallelization eligibility:** Tuần tự (`Wave 1.0`, chạy đầu tiên để mở khóa các nhánh worktree song song).

### `T-102` - Tạo và xác thực lược đồ `manifest/runtime.lock.json`
- **Unique task ID:** `T-102` (`Epic E1`, `Workstream WS-3`, chủ trì: `ROLE-RUNTIME`)
- **Objective:** Khóa phiên bản, kích thước byte và mã băm `sha256` đã xác thực của bản dựng `llama.cpp` `b12864` (`ubuntu-cuda-13.5-x64`) cùng gói `cudart` đi kèm.
- **Scope and expected outcome:** Tạo tệp `manifest/runtime.lock.json` đóng vai trò nguồn chân lý duy nhất cho công cụ cài đặt runtime và cổng tiền kiểm.
- **Technical implementation details:** Ghi chính xác lược đồ JSON tại mục 5.1 của RFC (`schema_version: 1`, `release_tag: "b12864"`, `cuda_version: "13.5"`, `runtime.sha256 = "a264b53ca01823068a2035856f9e042c0b0a166aff4b4418e6241d86a4fd496a"`, `cudart.sha256 = "c8bac87371713312b3eef65b616c87356c718bbb218e8287b220d942b5c91782"`, `install_dir: "/opt/local-ai/releases/b12864"`, `current_symlink: "/opt/local-ai/current"`).
- **Input and output:** Đầu vào là mục 5.1 của RFC. Đầu ra là tệp `manifest/runtime.lock.json` định dạng `LF`.
- **Dependencies:** `T-101`.
- **Files or components potentially affected:** `manifest/runtime.lock.json`.
- **Required skills and tools:** JSON Schema validation, `principle-type-system-discipline`.
- **Acceptance criteria:** Tệp phân tích cú pháp JSON thành công, không chứa ký tự `\r`, cả hai mã `sha256` dài đúng 64 ký tự hex thường, cả hai URL bắt đầu bằng `https://github.com/ggml-org/llama.cpp/releases/download/b12864/`.
- **Test requirements:** Xác thực bằng bộ kiểm tra JSON tự động trong `T-107`.
- **Definition of Done:** `manifest/runtime.lock.json` khớp 100% thông số RFC mục 5.1 và vượt qua kiểm tra cú pháp JSON.
- **Estimated complexity:** `S` (15 phút).
- **Parallelization eligibility:** Song song (`Wave 1.1`, chạy trong worktree riêng cùng `T-103` và `T-104`).

### `T-103` - Tạo và xác thực lược đồ `manifest/models.lock.json`
- **Unique task ID:** `T-103` (`Epic E1`, `Workstream WS-4`, chủ trì: `ROLE-MODEL`)
- **Objective:** Khóa danh mục 4 trọng số GGUF ứng viên và dự phòng kèm thông tin `hf_revision`, `size_bytes`, `sha256` và danh sách giấy phép hợp lệ `["Apache-2.0", "MIT"]`.
- **Scope and expected outcome:** Tạo tệp `manifest/models.lock.json` làm nguồn dữ liệu duy nhất cho `fetch-model.sh` và `benchmark.sh`.
- **Technical implementation details:** Ghi chính xác lược đồ mục 5.2 của RFC gồm 4 mục (`qwen3.5-9b-q6_k`, `mellum2.1-12b-thinking-q4_k_m`, `mellum2.1-12b-thinking-mtp-q4_k_m`, `qwen3.5-9b-q5_k_m`) với đầy đủ trường `selection_state`, `hf_repo`, `hf_revision`, `filename`, `download_path`, `size_bytes`, `sha256`, `license`, `recommended_ctx` và `estimated_vram_mib_np1`.
- **Input and output:** Đầu vào là mục 5.2 của RFC. Đầu ra là tệp `manifest/models.lock.json` định dạng `LF`.
- **Dependencies:** `T-101`.
- **Files or components potentially affected:** `manifest/models.lock.json`.
- **Required skills and tools:** JSON validation, `principle-type-system-discipline`.
- **Acceptance criteria:** Mọi phần tử trong `models[]` có `id` duy nhất, `license` nằm trong `allowed_licenses`, `sha256` dài đúng 64 ký tự hex và `size_bytes > 0`.
- **Test requirements:** Kiểm tra lược đồ tự động trong `T-107`.
- **Definition of Done:** `manifest/models.lock.json` khớp tuyệt đối mục 5.2 của RFC và vượt qua kiểm tra lược đồ.
- **Estimated complexity:** `S` (15 phút).
- **Parallelization eligibility:** Song song (`Wave 1.1`, chạy trong worktree riêng cùng `T-102` và `T-104`).

### `T-104` - Xây dựng `scripts/windows/update-wslconfig.ps1`
- **Unique task ID:** `T-104` (`Epic E2`, `Workstream WS-2`, chủ trì: `ROLE-INFRA`)
- **Objective:** Viết công cụ PowerShell kiểm tra và cập nhật an toàn tệp `C:\Users\huyquoc\.wslconfig` phù hợp với Windows 10 Build `19045.6466` theo `ADR-005` và `DR-08`.
- **Scope and expected outcome:** Tạo `scripts/windows/update-wslconfig.ps1` hỗ trợ `-CheckOnly`, `-Apply` và `-ConfigPath` (cho phép truyền đường dẫn giả lập khi chạy unit test mà không đụng tệp thật của máy chủ).
- **Technical implementation details:** Phân tích cú pháp INI theo từng section `[general]` và `[wsl2]`. Ở chế độ `-CheckOnly`, trả mã `11` nếu còn tồn tại `networkingMode=Mirrored` hoặc `firewall=false`, hoặc thiếu `instanceIdleTimeout=-1`. Ở chế độ `-Apply`, sao lưu nguyên trạng sang `.wslconfig.bak.<yyyyMMdd-HHmmss>` nếu có thay đổi, xóa `networkingMode` và `firewall`, giữ nguyên các khóa hợp lệ đang có của người dùng như `processors=10`, ghi tường minh `[general] instanceIdleTimeout=-1` và `[wsl2] vmIdleTimeout=-1`, `localhostForwarding=true`. Chạy lại lần hai không tạo thêm bản `.bak` mới nếu nội dung đã khớp trạng thái đích.
- **Input and output:** Đầu vào là tệp `.wslconfig` hiện hữu (hoặc đường dẫn `-ConfigPath`). Đầu ra là tệp `.wslconfig` chuẩn hóa, bản sao lưu `.bak` và mã thoát chuẩn (`0`, `11`, `12`).
- **Dependencies:** `T-101`.
- **Files or components potentially affected:** `scripts/windows/update-wslconfig.ps1`.
- **Required skills and tools:** PowerShell 5.1+, `principle-make-operations-idempotent`, `principle-boundary-discipline`.
- **Acceptance criteria:** Không làm mất khóa `processors=10`; loại bỏ triệt để `networkingMode=Mirrored` và `firewall=false`; chạy `-Apply` hai lần liên tiếp đều thoát `0` và lần hai không ghi lại tệp.
- **Test requirements:** Kiểm thử ngoại tuyến trên tệp INI tạm trong `T-107` (kiểm tra đủ mã `0`, `11`, `12` và bảo toàn khóa `processors=10`).
- **Definition of Done:** Script vượt qua kiểm tra cú pháp PowerShell AST và toàn bộ ca kiểm thử ngoại tuyến mà chưa chạm vào `C:\Users\huyquoc\.wslconfig` thật.
- **Estimated complexity:** `M` (40 phút).
- **Parallelization eligibility:** Song song (`Wave 1.1`, chạy trong worktree riêng cùng `T-102` và `T-103`).

### `T-105` - Xây dựng `scripts/wsl/sanitize-wsl.sh`
- **Unique task ID:** `T-105` (`Epic E2`, `Workstream WS-2`, chủ trì: `ROLE-INFRA`)
- **Objective:** Viết script Bash thực thi chính sách vệ sinh dịch vụ nền trong WSL2 Ubuntu theo `DR-08` và mục 3.3 của RFC.
- **Scope and expected outcome:** Tạo `scripts/wsl/sanitize-wsl.sh` hỗ trợ `--check` (chỉ đọc) và `--apply` (lũy đẳng, yêu cầu `root`).
- **Technical implementation details:** Bật `set -euo pipefail`. Chế độ `--check` kiểm tra `snap.ollama.listener.service`, `cloudflared.service`, `ssh.socket` và `ssh.service`: nếu bất kỳ đơn vị nào đang `active` hoặc `listening`, in bảng tóm tắt trạng thái từng unit ra `stdout` và thoát mã `11`; nếu tất cả đã tắt thì thoát `0`. Chế độ `--apply` kiểm tra `id -u == 0` (thiếu trả `14`), ghi ảnh chụp trạng thái trước thay đổi (`is-enabled`, `is-active` và danh sách đích ingress đã lọc bỏ mọi chuỗi `--token` hoặc khóa bí mật theo `RTD-06`) vào `/var/backups/local-ai/wsl-services-state.json` (`0600 root:root`), sau đó dừng và `mask` `snap.ollama.listener.service`, dừng và `disable` `cloudflared.service`, `ssh.socket`, `ssh.service`, đồng thời xác nhận không đụng vào `postgresql@18-main`, `redis-server` hay thư mục `/var/snap/ollama/common/models/blobs`.
- **Input and output:** Đầu vào là trạng thái `systemd` trong Ubuntu. Đầu ra là tóm tắt trạng thái từng unit trên `stdout`, bản chụp phục hồi `/var/backups/local-ai/wsl-services-state.json` và mã thoát `0`, `11` hoặc `14`.
- **Dependencies:** `T-101`, `T-104` (tuần tự trong phạm vi `ROLE-INFRA` để mỗi đợt một vai trò chỉ làm một Task).
- **Files or components potentially affected:** `scripts/wsl/sanitize-wsl.sh`.
- **Required skills and tools:** Bash, `systemd` (`systemctl`), `ss`, `principle-make-operations-idempotent`, quy tắc an toàn không lộ bí mật.
- **Acceptance criteria:** `--check` trả `11` khi có daemon cấm đang chạy và trả `0` khi sạch; bản sao lưu trạng thái không chứa token `cloudflared`; hỗ trợ biến môi trường ghi đè đường dẫn lệnh `systemctl` để phục vụ mock test ngoại tuyến.
- **Test requirements:** Kiểm thử bằng mock `systemctl` trong `T-107`.
- **Definition of Done:** Vượt qua `bash -n`, không có ký tự `\r` và vượt qua 100% ca test ngoại tuyến tại `IC-1`.
- **Estimated complexity:** `M` (45 phút).
- **Parallelization eligibility:** Song song (`Wave 1.2`, chạy trong worktree riêng đồng thời với `T-106`).

### `T-106` - Xây dựng `scripts/wsl/install-runtime.sh`
- **Unique task ID:** `T-106` (`Epic E2`, `Workstream WS-3`, chủ trì: `ROLE-RUNTIME`)
- **Objective:** Viết script cài đặt lũy đẳng gói nhị phân `llama.cpp` `b12864` (`ubuntu-cuda-13.5-x64`) và `cudart` trên phân vùng `ext4` của WSL2 theo `ADR-004` và mục 3.3 của RFC.
- **Scope and expected outcome:** Tạo `scripts/wsl/install-runtime.sh --manifest <path>` tải, xác minh mã băm, chuẩn hóa thư mục giải nén, kiểm tra thư viện động và trỏ nguyên tử symlink `/opt/local-ai/current`.
- **Technical implementation details:** Dùng `python3` chuẩn có sẵn trên Ubuntu 26.04 để đọc và kiểm tra lược đồ `manifest/runtime.lock.json` (`RTD-01`, lỗi lược đồ trả `12`). Nếu `/opt/local-ai/releases/<tag>/llama-server` đã tồn tại, symlink `/opt/local-ai/current` đã trỏ đúng và tệp dấu kiểm chứng `.verified.sha256` khớp cấu trúc manifest, kết thúc ngay với mã `0`. Ngược lại, kiểm tra quyền `root` (sai trả `14`) và dung lượng trống trên `/opt` tối thiểu `3 GiB` (thiếu trả `10`). Tải hai gói `runtime` và `cudart` vào `/opt/local-ai/releases/.tmp-<tag>/` bằng `curl --fail --location --proto '=https' --tlsv1.2 --retry 5 -C -`, kiểm tra `size_bytes` và `sha256sum` (sai xóa `.tmp-<tag>` và trả `12`). Giải nén vào `.staging-<tag>`, gom `llama-server`, `llama-bench`, `llama-cli` và toàn bộ `*.so*` (giữ nguyên symlink nội bộ bằng `cp -a`) về gốc `/opt/local-ai/releases/<tag>/`, chạy `LD_LIBRARY_PATH="/opt/local-ai/releases/<tag>:/usr/lib/wsl/lib" ldd /opt/local-ai/releases/<tag>/llama-server` xác nhận không có dòng `not found` (`RTD-01`), sau đó trỏ nguyên tử `ln -sfn "/opt/local-ai/releases/<tag>" /opt/local-ai/current`.
- **Input and output:** Đầu vào là `manifest/runtime.lock.json`. Đầu ra là cây cài đặt `/opt/local-ai/releases/b12864`, symlink `/opt/local-ai/current` và mã thoát chuẩn (`0`, `10`, `12`, `14`).
- **Dependencies:** `T-102`.
- **Files or components potentially affected:** `scripts/wsl/install-runtime.sh`.
- **Required skills and tools:** Bash, `python3`, `curl`, `sha256sum`, `tar`, `ldd`, `principle-make-operations-idempotent`.
- **Acceptance criteria:** Bắt đúng lỗi sai mã băm với mã `12` và dọn sạch thư mục tạm; phát hiện thiếu thư viện động qua `ldd` trước khi đổi symlink; chạy lại trên bản cài sạch trả mã `0` tức thì.
- **Test requirements:** Kiểm thử ngoại tuyến bằng kho lưu trữ `.tar.gz` giả lập cục bộ (`file://`) trong `T-107`.
- **Definition of Done:** Vượt qua `bash -n` và toàn bộ kịch bản test ngoại tuyến tại `IC-1`.
- **Estimated complexity:** `M` (50 phút).
- **Parallelization eligibility:** Song song (`Wave 1.2`, chạy trong worktree riêng đồng thời với `T-105`).

### `T-107` - Xây dựng và thực thi bộ kiểm thử ngoại tuyến Pha 1 (`IC-1`)
- **Unique task ID:** `T-107` (`Epic E2`, `Workstream WS-6`, chủ trì: `ROLE-QA`)
- **Objective:** Kiểm chứng độc lập toàn bộ tệp manifest và script của Pha 1 bằng dữ liệu giả lập cục bộ trước khi cho phép chạy bất kỳ lệnh thay đổi nào lên máy chủ Windows hoặc WSL2.
- **Scope and expected outcome:** Tạo `tests/wsl/test-phase1-offline.sh` (kèm kiểm tra PowerShell cho `update-wslconfig.ps1`) và xác nhận cổng tích hợp `IC-1` đạt 100%.
- **Technical implementation details:** Kiểm tra không tồn tại byte `\r` trong toàn bộ `manifest/*.json` và `scripts/wsl/*.sh`. Chạy các ca kiểm thử: (1) xác thực lược đồ `runtime.lock.json` và `models.lock.json`; (2) gọi `update-wslconfig.ps1` trên tệp INI tạm có `networkingMode=Mirrored` và `firewall=false`, xác nhận `-CheckOnly` trả `11`, `-Apply` tạo `.bak`, giữ `processors=10` và trả `0`; (3) gọi `sanitize-wsl.sh --check` với mock `systemctl` trả `active` -> mã `11`, trả `inactive` -> mã `0`; (4) gọi `install-runtime.sh` với gói `.tar.gz` giả sai mã băm -> mã `12` và thư mục tạm bị xóa sạch.
- **Input and output:** Đầu vào là kết quả hợp nhất của `T-101` đến `T-106`. Đầu ra là `tests/wsl/test-phase1-offline.sh` và kết quả vượt cổng `IC-1`.
- **Dependencies:** `T-102`, `T-103`, `T-104`, `T-105`, `T-106`.
- **Files or components potentially affected:** `tests/wsl/test-phase1-offline.sh`.
- **Required skills and tools:** Bash, PowerShell, `python3`, `principle-test-behavior-not-implementation`, `principle-prove-it-works`.
- **Acceptance criteria:** 100% ca kiểm thử dương tính và âm tính trả đúng mã thoát quy định; không chạm tới `.wslconfig` thật hay dịch vụ WSL2 thật trong lúc chạy unit test.
- **Test requirements:** Tự thực thi toàn bộ suite và trả mã thoát `0`.
- **Definition of Done:** Cổng `IC-1` được đánh dấu xanh trong nhật ký thực thi, mở khóa `T-108`.
- **Estimated complexity:** `M` (45 phút).
- **Parallelization eligibility:** Tuần tự (`Wave 1.3`, điểm hội tụ bắt buộc `IC-1`).

### `T-108` - Thực thi làm sạch `.wslconfig` và vệ sinh WSL2 Ubuntu (`DR-08`)
- **Unique task ID:** `T-108` (`Epic E3`, `Workstream WS-2`, chủ trì: `ROLE-INFRA`, kiểm toán độc lập: `ROLE-SEC`)
- **Objective:** Áp dụng cấu hình `.wslconfig` chuẩn hóa và thực thi vệ sinh các dịch vụ nền trong WSL2 Ubuntu theo phê duyệt `DR-08` của chủ dự án.
- **Scope and expected outcome:** Máy ảo WSL2 khởi động sạch không còn cảnh báo `Mirrored` hay `firewall=false`, ba dịch vụ cấm (`snap.ollama.listener.service`, `cloudflared.service`, `ssh.socket` + `ssh.service`) ngừng chạy hoàn toàn, trong khi `postgresql@18-main` và `redis-server` tiếp tục hoạt động bình thường.
- **Technical implementation details:** Chạy `scripts/windows/update-wslconfig.ps1 -Apply`, ghi nhận đường dẫn tệp `.wslconfig.bak.<timestamp>`. Thực hiện `wsl.exe --shutdown`, chờ đủ 10 giây (vượt ngưỡng 8 giây của WSL2), khởi động lại Ubuntu và kiểm tra `wsl --status` không còn cảnh báo cấu hình. Chạy `wsl.exe -d Ubuntu -u root -- bash /mnt/f/huy/demo-llm-coding/scripts/wsl/sanitize-wsl.sh --apply`, sau đó chạy `--check` xác nhận mã thoát `0`. Tiếp đó `ROLE-SEC` chạy kiểm tra chỉ đọc `ss -tulpn`, `systemctl status` và `Get-NetTCPConnection`, xuất biên bản `.audit/security-audit-phase1.md`.
- **Input and output:** Đầu vào là cổng `IC-1` xanh. Đầu ra là môi trường WSL2 sạch, tệp phục hồi `/var/backups/local-ai/wsl-services-state.json` và biên bản `.audit/security-audit-phase1.md`.
- **Dependencies:** `T-107`.
- **Files or components potentially affected:** `C:\Users\huyquoc\.wslconfig` (kèm bản `.bak`), cấu hình `systemd` của WSL2 Ubuntu và `.audit/security-audit-phase1.md`.
- **Required skills and tools:** PowerShell, `wsl.exe`, `systemctl`, `ss`, kỹ năng kiểm toán bảo mật mạng.
- **Acceptance criteria:** `sanitize-wsl.sh --check` thoát `0`; cổng `11434`, `20241` và `0.0.0.0:22` biến mất khỏi `ss -tulpn`; cổng `5432` (`postgresql`) và `6379` (`redis`) vẫn lắng nghe bình thường; không in bất kỳ khóa bí mật nào ra màn hình hay biên bản.
- **Test requirements:** Xác minh trực tiếp bằng `ROLE-SEC` qua `ss -tulpn` và `Get-NetTCPConnection`.
- **Definition of Done:** `ROLE-SEC` ký xác nhận `PASS` trong `.audit/security-audit-phase1.md`.
- **Estimated complexity:** `M` (30 phút).
- **Parallelization eligibility:** Tuần tự bắt buộc (`Wave 1.4`, thực hiện `wsl --shutdown` trên máy ảo dùng chung).

### `T-109` - Cài đặt thực tế `llama.cpp` `b12864` CUDA 13.5 vào `/opt/local-ai`
- **Unique task ID:** `T-109` (`Epic E3`, `Workstream WS-3`, chủ trì: `ROLE-RUNTIME`)
- **Objective:** Cài đặt và xác minh hoạt động của bản dựng `llama.cpp` `b12864` (`ubuntu-cuda-13.5-x64`) trên phân vùng `ext4` nội bộ của WSL2 Ubuntu.
- **Scope and expected outcome:** `/opt/local-ai/current/llama-server` và `llama-bench` sẵn sàng thực thi, liên kết sạch với `libcuda.so.1` của `/usr/lib/wsl/lib` và nhận diện đúng GPU `NVIDIA GeForce RTX 3060`.
- **Technical implementation details:** Chạy `install-runtime.sh --manifest /mnt/f/huy/demo-llm-coding/manifest/runtime.lock.json` với quyền `root` trong Ubuntu. Kiểm tra đầu ra của `LD_LIBRARY_PATH=/opt/local-ai/current:/usr/lib/wsl/lib /opt/local-ai/current/llama-bench --list-devices` xác nhận hiển thị `CUDA0: NVIDIA GeForce RTX 3060` với tổng bộ nhớ `12288 MiB`. Chạy lại `install-runtime.sh` lần thứ hai để xác minh nhánh lũy đẳng thoát `0` dưới 2 giây.
- **Input and output:** Đầu vào là `manifest/runtime.lock.json` và môi trường WSL2 đã làm sạch ở `T-108`. Đầu ra là `/opt/local-ai/releases/b12864` và symlink `/opt/local-ai/current`.
- **Dependencies:** `T-108`.
- **Files or components potentially affected:** `/opt/local-ai/` bên trong `ext4.vhdx` của WSL2.
- **Required skills and tools:** WSL2 Ubuntu, CUDA `/dev/dxg`, `ldd`, `principle-prove-it-works`.
- **Acceptance criteria:** `llama-server --version` báo đúng bản `b12864`; `llama-bench --list-devices` liệt kê `RTX 3060`; lần chạy thứ hai thoát `0` không tải lại tệp.
- **Test requirements:** Kiểm tra mã thoát và đầu ra thực tế của binary trên WSL2.
- **Definition of Done:** Binary chạy sạch trên `/dev/dxg` và được ghi nhận vào nhật ký quyết định.
- **Estimated complexity:** `S` (25 phút, tính cả thời gian tải ~675 MB gói runtime và cudart).
- **Parallelization eligibility:** Tuần tự bắt buộc (`Wave 1.5`, ghi trực tiếp lên `/opt/local-ai`).

### `T-110` - Thực nghiệm và nghiệm thu Cổng `G1` (Vòng đời nhàn rỗi WSL2 90 giây trên Windows 10)
- **Unique task ID:** `T-110` (`Epic E3`, `Workstream WS-6`, chủ trì: `ROLE-QA`)
- **Objective:** Giải quyết ẩn số kỹ thuật `DR-11a` bằng thực nghiệm đo trực tiếp xem cấu hình `instanceIdleTimeout=-1` và `vmIdleTimeout=-1` có giữ sống dịch vụ `systemd` sau 90 giây đóng toàn bộ cửa sổ `wsl.exe` trên Windows 10 Build `19045.6466` hay không.
- **Scope and expected outcome:** Có bằng chứng định lượng rõ ràng tại `.audit/verification-g1.log` để khóa chế độ `KeepAliveMode` (`disabled` hoặc `enabled`) cho `start-session.ps1` ở Pha 3.
- **Technical implementation details:** Khởi chạy một dịch vụ thử nghiệm nhẹ `systemd-run --unit=local-ai-g1-probe /bin/sleep 300` bên trong Ubuntu, thoát hoàn toàn mọi tiến trình `wsl.exe` và `wslhost.exe` phía Windows (kiểm tra bằng `Get-Process wsl*`), chờ đủ 95 giây trên PowerShell mà không gọi bất kỳ lệnh `wsl.exe` nào xen giữa (vì gọi `wsl --list --running` hay `wsl` giữa chừng có thể làm mới bộ đếm idle), sau khi hết 95 giây kiểm tra `wsl.exe --list --running` và `systemctl is-active local-ai-g1-probe`, rồi dọn sạch unit thử nghiệm.
- **Input and output:** Đầu vào là `.wslconfig` đã áp dụng ở `T-108`. Đầu ra là `.audit/verification-g1.log` và dòng quyết định chốt `DR-11a` trong `.audit/decisions.tsv`.
- **Dependencies:** `T-109`.
- **Files or components potentially affected:** `.audit/verification-g1.log`, `.audit/decisions.tsv`.
- **Required skills and tools:** PowerShell, `systemd-run`, `principle-explain-the-number`, `principle-prove-it-works`.
- **Acceptance criteria:** Quá trình chờ 95 giây không có bất kỳ tiến trình `wsl.exe` nào chạm vào máy ảo; trạng thái sống hoặc tự tắt của `local-ai-g1-probe` được ghi lại chính xác kèm dấu thời gian để khóa nhánh thiết kế của `T-303`.
- **Test requirements:** Phép thử thực nghiệm trực tiếp 95 giây không can thiệp.
- **Definition of Done:** Cổng `G1` hoàn tất với kết luận nhị phân rõ ràng (`VM_PERSISTED` hoặc `VM_TERMINATED_NEEDS_HANDLE`).
- **Estimated complexity:** `S` (15 phút).
- **Parallelization eligibility:** Tuần tự bắt buộc (`Wave 1.6`, cấm mọi tác vụ khác gọi `wsl.exe` trong suốt 95 giây đo).

### `T-111` - Thực nghiệm biên bộ nhớ `/dev/dxg` WDDM và nghiệm thu Cổng `G2` (`DR-11b`)
- **Unique task ID:** `T-111` (`Epic E3`, `Workstream WS-6`, chủ trì: `ROLE-QA`, phối hợp: `ROLE-RUNTIME`)
- **Objective:** Giải quyết ẩn số `DR-11b` bằng cách đo hành vi thực tế của `/dev/dxg` trên driver `621.40` khi cấp phát sát và vượt ngưỡng VRAM vật lý, từ đó khóa công thức biên an toàn `LOCAL_AI_MIN_FREE_VRAM_MIB`.
- **Scope and expected outcome:** Xác định rõ `/dev/dxg` trả lỗi `cudaErrorMemoryAllocation` tức thời hay đẩy trang sang Shared GPU Memory (`DDR3-1600`), lưu bằng chứng tại `.audit/verification-g2.log` và khóa ngưỡng `LOCAL_AI_MIN_FREE_VRAM_MIB` ban đầu cho Pha 2.
- **Technical implementation details:** Theo `RTD-08`, đo đồng thời `/usr/lib/wsl/lib/nvidia-smi` và bộ đếm hiệu năng Windows `\GPU Adapter Memory(*)\Dedicated Usage` cùng `\GPU Adapter Memory(*)\Shared Usage`. Chạy script kiểm tra ngắn qua `python3` `ctypes` gọi `libcuda.so.1` (`cuMemAlloc_v2`) tăng từng bước `512 MiB` dưới giới hạn `timeout 30s` (và đối chiếu nhanh với một lần khởi chạy `llama-server --fit off -ngl 999` vượt ngân sách KV nếu cần) mà không treo giao diện Windows. Nếu `/dev/dxg` báo lỗi OOM ngay khi chạm trần `Dedicated`, đặt công thức biên `peak_model_vram_mib + 600` (tối thiểu `9000 MiB`); nếu WDDM âm thầm tăng `Shared Usage > 256 MiB`, đặt công thức biên cứng `peak_model_vram_mib + 1024` (tối thiểu `9200` đến `9500 MiB`) để `preflight.sh` chặn từ cửa bằng mã thoát `10`.
- **Input and output:** Đầu vào là runtime CUDA 13.5 từ `T-109`. Đầu ra là `.audit/verification-g2.log` và ngưỡng `LOCAL_AI_MIN_FREE_VRAM_MIB` ghi nhận trong `.audit/decisions.tsv`.
- **Dependencies:** `T-110`.
- **Files or components potentially affected:** `.audit/verification-g2.log`, `.audit/decisions.tsv`.
- **Required skills and tools:** CUDA Driver API (`libcuda.so.1`), `nvidia-smi`, Windows Performance Counters, `principle-explain-the-number`.
- **Acceptance criteria:** Sau khi kết thúc phép thử, 100% bộ nhớ thử nghiệm được giải phóng, màn hình Windows hoạt động bình thường, biên bản ghi rõ số liệu `Dedicated Usage` và `Shared Usage` ở từng nấc cấp phát.
- **Test requirements:** Phép đo thực nghiệm có giới hạn thời gian `timeout 30s` và kiểm tra thu hồi VRAM sau khi thoát.
- **Definition of Done:** Cổng `G2` đạt, toàn bộ tiêu chí thoát của Pha `P1` (`M1`) hoàn tất.
- **Estimated complexity:** `M` (35 phút).
- **Parallelization eligibility:** Tuần tự bắt buộc (`Wave 1.7`, độc chiếm GPU RTX 3060).

---

## Pha `P2`: Tải trọng số GGUF, Benchmark đối kháng Model và Cổng `G3` (`M2`)

### `T-201` - Xây dựng `scripts/wsl/fetch-model.sh`
- **Unique task ID:** `T-201` (`Epic E4`, `Workstream WS-4`, chủ trì: `ROLE-MODEL`)
- **Objective:** Viết công cụ tải, xác minh giấy phép OSI, kiểm tra dung lượng trống `ext4`, kiểm tra mã băm `sha256sum` và kích hoạt nguyên tử trọng số GGUF theo `ADR-004` và mục 3.3 của RFC.
- **Scope and expected outcome:** Tạo `scripts/wsl/fetch-model.sh --manifest <path> --model-id <id> [--activate-role <agent|fim>]` chạy lũy đẳng và an toàn trước sự cố đứt mạng giữa chừng.
- **Technical implementation details:** Đọc `manifest/models.lock.json` bằng `python3`. Kiểm tra `model.license` nằm trong `allowed_licenses` (`["Apache-2.0", "MIT"]`, sai trả `12`). Kiểm tra dung lượng trống trên `/var/lib/local-ai/models` (hoặc `/`) lớn hơn `size_bytes + 10737418240` (`10 GiB`, thiếu trả `10`). Nếu tệp đích `/var/lib/local-ai/models/<filename>` đã tồn tại, khớp đúng `size_bytes` và khớp `sha256` (hỗ trợ kiểm tra nhanh qua tệp dấu `.sha256` thuộc quyền `root` khớp `inode/mtime/size` và cờ `--verify-full` để băm lại toàn phần), bỏ qua bước tải. Khi cần tải, dựng URL cố định `https://huggingface.co/${hf_repo}/resolve/${hf_revision}/${download_path}?download=true` (`RTD-05`, hoặc hỗ trợ `LOCAL_AI_HF_BASE_URL` cho mock test ngoại tuyến), tải bằng `curl --fail --location --proto '=https' --tlsv1.2 -C - -o "<filename>.part"`, kiểm tra `size_bytes` và `sha256sum` (sai xóa ngay `<filename>.part` và trả `12`), `chmod 0644`, `mv -f` nguyên tử sang `<filename>`, và cập nhật symlink `active-<role>.gguf` nếu có `--activate-role`.
- **Input and output:** Đầu vào là `manifest/models.lock.json` và tham số `--model-id`. Đầu ra là tệp `.gguf` đã xác thực tại `/var/lib/local-ai/models/`, symlink `active-<role>.gguf` (tùy chọn) và mã thoát chuẩn (`0`, `10`, `12`, `14`).
- **Dependencies:** `T-103`, `T-111`.
- **Files or components potentially affected:** `scripts/wsl/fetch-model.sh`.
- **Required skills and tools:** Bash, `python3`, `curl`, `sha256sum`, `df`, `stat`, `principle-make-operations-idempotent`, `principle-boundary-discipline`.
- **Acceptance criteria:** Từ chối ngay model có giấy phép ngoài danh sách với mã `12`; xóa sạch `.part` khi mã băm sai; chạy lại trên tệp đã tải thành công thoát `0` không tải lại.
- **Test requirements:** Kiểm thử ngoại tuyến toàn diện các nhánh lỗi `10`, `12` và nhánh thành công `0` trong `T-204`.
- **Definition of Done:** Vượt qua `bash -n` và toàn bộ bộ kiểm thử `IC-2`.
- **Estimated complexity:** `M` (45 phút).
- **Parallelization eligibility:** Song song (`Wave 2.1`, chạy trong worktree riêng đồng thời với `T-202`).

### `T-202` - Xây dựng `profiles/agent.env` và `profiles/fim.env.example`
- **Unique task ID:** `T-202` (`Epic E4`, `Workstream WS-3`, chủ trì: `ROLE-RUNTIME`)
- **Objective:** Thiết lập tệp cấu hình tham số chuẩn cho dịch vụ `local-ai@agent.service` trên cổng `9931` và tệp mẫu dự phòng cho `local-ai@fim.service` trên cổng `9932` ở v1.1.
- **Scope and expected outcome:** Tạo `profiles/agent.env` tuân thủ toàn bộ quy tắc kiểu dữ liệu tại mục 5.3 của RFC và `profiles/fim.env.example` sẵn sàng cho mở rộng cộng thêm theo `ADR-002`.
- **Technical implementation details:** Ghi đầy đủ các khóa trong `profiles/agent.env`: `LOCAL_AI_ROLE=agent`, `LOCAL_AI_HOST=127.0.0.1`, `LOCAL_AI_PORT=9931`, `LOCAL_AI_MODEL_PATH=/var/lib/local-ai/models/active-agent.gguf`, `LOCAL_AI_ALIAS=local-coder-agent`, `LOCAL_AI_CTX_SIZE=32768`, `LOCAL_AI_PARALLEL=1`, `LOCAL_AI_BATCH_SIZE=2048`, `LOCAL_AI_UBATCH_SIZE=512`, `LOCAL_AI_CACHE_TYPE_K=q8_0`, `LOCAL_AI_CACHE_TYPE_V=q8_0`, `LOCAL_AI_CACHE_RAM_MIB=4096`, `LOCAL_AI_LOAD_MODE=auto`, `LOCAL_AI_MIN_FREE_VRAM_MIB` (áp giá trị từ cổng `G2`, mặc định `9200`), `LOCAL_AI_API_KEY_FILE=/etc/local-ai/api.key`, `LOCAL_AI_CORS_ORIGINS=localhost`. Tạo `profiles/fim.env.example` với `LOCAL_AI_ROLE=fim`, `LOCAL_AI_PORT=9932`, `LOCAL_AI_ALIAS=local-coder-fim`, `LOCAL_AI_CTX_SIZE=8192`, `LOCAL_AI_CACHE_RAM_MIB=1024`.
- **Input and output:** Đầu vào là mục 5.3 của RFC và kết quả cổng `G2` (`T-111`). Đầu ra là `profiles/agent.env` và `profiles/fim.env.example`.
- **Dependencies:** `T-111`.
- **Files or components potentially affected:** `profiles/agent.env`, `profiles/fim.env.example`.
- **Required skills and tools:** Cấu hình `systemd` `EnvironmentFile`, `principle-type-system-discipline`.
- **Acceptance criteria:** Mọi dòng cấu hình tuân thủ cú pháp `KEY=VALUE` không khoảng trắng thừa, không chứa ký tự `\r`, khớp 100% tên biến trong `systemd/local-ai@.service` mục 3.4 của RFC.
- **Test requirements:** Đối chiếu tự động danh sách biến với đặc tả `preflight.sh` trong `T-204` và `T-304`.
- **Definition of Done:** Hai tệp hồ sơ hợp lệ cú pháp và vượt qua kiểm tra `IC-2`.
- **Estimated complexity:** `S` (20 phút).
- **Parallelization eligibility:** Song song (`Wave 2.1`, chạy trong worktree riêng đồng thời với `T-201`).

### `T-203` - Xây dựng `scripts/wsl/benchmark.sh`
- **Unique task ID:** `T-203` (`Epic E4`, `Workstream WS-4`, chủ trì: `ROLE-MODEL`)
- **Objective:** Viết bộ công cụ đo kiểm tự động kết hợp tốc độ phần cứng (`llama-bench`) và độ chính xác gọi hàm sửa nhiều tệp qua HTTP API (`--jinja`) để phục vụ cổng nghiệm thu `G3` (`DR-10`).
- **Scope and expected outcome:** Tạo `scripts/wsl/benchmark.sh` chạy lặp lại có kiểm soát trên từng model ứng viên và xuất kết quả định lượng JSON kèm bảng Markdown đối chiếu.
- **Technical implementation details:** Áp dụng chặt chẽ quy chuẩn của kỹ năng `benchmark-checklist` và `principle-explain-the-number`:
  1. Trước khi đo, ghi nhận tải nền CPU (`uptime`, `nproc`), trạng thái xung/điện/VRAM của GPU (`nvidia-smi`) và xác nhận không có tiến trình `llama-server` nào khác đang chiếm VRAM.
  2. Chạy `/opt/local-ai/current/llama-bench -m <gguf> -ngl 999 -fa 1 -ctk q8_0 -ctv q8_0 -b 2048 -ub 512 -p 512 -n 128 -d 0,4096,16384,31744 -r 5 -o json`, trích xuất trung vị (median), khoảng dao động (min-max) và hiệu suất băng thông bộ nhớ thực tế so với trần `360 GB/s`.
  3. Khởi chạy tạm thời `/opt/local-ai/current/llama-server` trên `127.0.0.1:19931` với đúng cờ sản xuất (`--fit off -ngl 999 -c 32768 -np 1 -fa on -ctk q8_0 -ctv q8_0 --no-webui`), gửi tuần tự 5 kịch bản coding agent đa tệp chuẩn OpenAI `tools` (1: đọc nhiều tệp liên quan; 2: tìm kiếm biểu thức chính quy trong kho mã; 3: sinh bản vá chỉnh sửa chính xác 2 tệp cùng lúc; 4: gọi lệnh chạy unit test và phân tích lỗi; 5: từ chối sửa tệp ngoài phạm vi và trả lời tổng hợp sau kết quả tool) lặp 3 đến 5 vòng với `temperature: 0.1`.
  4. Bộ chấm điểm `python3` tích hợp sẵn kiểm tra: mã HTTP `200`, cú pháp `JSON.loads(tool_call.function.arguments)` hợp lệ 100%, đủ khóa bắt buộc theo JSON Schema của từng tool, không rò chuỗi `<think>` hoặc `</think>` vào bên trong đối số JSON của tool, ghi lại TTFT, tốc độ sinh mã đầu cuối và đỉnh VRAM `nvidia-smi`.
- **Input and output:** Đầu vào là danh sách `--model-id` từ `manifest/models.lock.json` và tham số từ `profiles/agent.env`. Đầu ra là tệp kết quả JSON thô và báo cáo tổng hợp Markdown.
- **Dependencies:** `T-201`, `T-202`.
- **Files or components potentially affected:** `scripts/wsl/benchmark.sh`.
- **Required skills and tools:** Bash, `python3`, `llama-bench`, `llama-server`, `nvidia-smi`, kỹ năng `benchmark-checklist`, `principle-explain-the-number`.
- **Acceptance criteria:** Tiến trình `llama-server` tạm trên cổng `19931` luôn được dọn sạch bằng `trap EXIT` kể cả khi có lỗi; bộ chấm điểm phát hiện chính xác lỗi thiếu trường JSON và lỗi rò thẻ `<think>`.
- **Test requirements:** Kiểm thử ngoại tuyến bộ chấm điểm JSON và logic `trap` trong `T-204`.
- **Definition of Done:** Vượt qua `bash -n` và toàn bộ bài kiểm thử ngoại tuyến của `IC-2`.
- **Estimated complexity:** `L` (75 phút).
- **Parallelization eligibility:** Tuần tự trong luồng viết mã (`Wave 2.2`, phụ thuộc đầu ra của `T-201` và `T-202`).

### `T-204` - Xây dựng và thực thi bộ kiểm thử ngoại tuyến Pha 2 (`IC-2`)
- **Unique task ID:** `T-204` (`Epic E4`, `Workstream WS-6`, chủ trì: `ROLE-QA`)
- **Objective:** Xác minh độc lập tính đúng đắn của `fetch-model.sh`, `profiles/agent.env` và bộ chấm điểm trong `benchmark.sh` trước khi tải ~15.5 GB trọng số thật.
- **Scope and expected outcome:** Tạo `tests/wsl/test-phase2-offline.sh` và xác nhận cổng tích hợp `IC-2` đạt 100%.
- **Technical implementation details:** Dùng tệp GGUF giả kích thước nhỏ phục vụ qua `LOCAL_AI_HF_BASE_URL=file://...` để kiểm tra: (1) `fetch-model.sh` chặn giấy phép `Qwen-Research` hoặc `MNPL-0.1` với mã thoát `12`; (2) chặn thiếu dung lượng ổ đĩa (qua biến ngưỡng thử nghiệm) với mã `10`; (3) xóa sạch tệp `.part` và trả mã `12` khi sai `sha256`; (4) tải thành công, đổi tên nguyên tử và trỏ đúng `active-agent.gguf` với mã `0`; (5) kiểm tra bộ chấm điểm của `benchmark.sh` bắt đúng payload JSON gãy hoặc rò `<think>`.
- **Input and output:** Đầu vào là mã nguồn từ `T-201`, `T-202`, `T-203`. Đầu ra là `tests/wsl/test-phase2-offline.sh` và chứng nhận `IC-2` xanh.
- **Dependencies:** `T-201`, `T-202`, `T-203`.
- **Files or components potentially affected:** `tests/wsl/test-phase2-offline.sh`.
- **Required skills and tools:** Bash, `python3`, `principle-test-behavior-not-implementation`.
- **Acceptance criteria:** Toàn bộ ca kiểm thử đạt 100% mã thoát kỳ vọng và tự dọn sạch thư mục tạm sau khi chạy.
- **Test requirements:** Thực thi trực tiếp `tests/wsl/test-phase2-offline.sh` trả mã `0`.
- **Definition of Done:** Cổng `IC-2` xanh, cho phép tiến hành `T-205`.
- **Estimated complexity:** `M` (40 phút).
- **Parallelization eligibility:** Tuần tự (`Wave 2.3`, điểm hội tụ `IC-2`).

### `T-205` - Tải và xác minh `sha256sum` các model ứng viên trên `/var/lib/local-ai/models`
- **Unique task ID:** `T-205` (`Epic E5`, `Workstream WS-4`, chủ trì: `ROLE-MODEL`)
- **Objective:** Tải về phân vùng `ext4` nội bộ của WSL2 và xác thực mã băm `sha256` cho hai ứng viên chính `qwen3.5-9b-q6_k` (`7.46 GB`) và `mellum2.1-12b-thinking-q4_k_m` (`8.07 GB`).
- **Scope and expected outcome:** Hai tệp trọng số ứng viên (và `mellum2.1-12b-thinking-mtp-q4_k_m` nếu cần đối chứng MTP) nằm sẵn sàng tại `/var/lib/local-ai/models/` với quyền `0644`, khớp tuyệt đối kích thước byte và `sha256` trong `manifest/models.lock.json`.
- **Technical implementation details:** Chạy tuần tự `fetch-model.sh --manifest manifest/models.lock.json --model-id qwen3.5-9b-q6_k` và `--model-id mellum2.1-12b-thinking-q4_k_m`. Kiểm tra dung lượng trống trên ổ `C:` của Windows và `/` của WSL2 sau khi tải bảo đảm vẫn còn trên `125 GiB` trống. Gọi lại `fetch-model.sh` cho từng model để xác nhận tính lũy đẳng thoát `0` tức thì.
- **Input and output:** Đầu vào là `manifest/models.lock.json` và cổng `IC-2` xanh. Đầu ra là các tệp `.gguf` đã xác thực trên `/var/lib/local-ai/models/`.
- **Dependencies:** `T-204`.
- **Files or components potentially affected:** `/var/lib/local-ai/models/` trên `ext4.vhdx`.
- **Required skills and tools:** WSL2 Ubuntu, `curl`, `sha256sum`, `df`.
- **Acceptance criteria:** Không còn bất kỳ tệp `.part` nào tồn đọng; mã băm `sha256sum` thực tế khớp 100% với `models.lock.json`; dung lượng trống trên `C:` lớn hơn `125 GiB`.
- **Test requirements:** Kiểm tra `ls -la /var/lib/local-ai/models` và chạy lại lệnh lũy đẳng.
- **Definition of Done:** Trọng số ứng viên sẵn sàng cho bài đo đối kháng cổng `G3`.
- **Estimated complexity:** `M` (45 đến 90 phút tùy tốc độ đường truyền mạng).
- **Parallelization eligibility:** Tuần tự bắt buộc (`Wave 2.4`, chiếm dụng băng thông mạng và ghi đĩa lớn trên `ext4.vhdx`).

### `T-206` - Thực thi đối kháng `benchmark.sh`, nghiệm thu Cổng `G3` và khóa model chiến thắng (`DR-10`)
- **Unique task ID:** `T-206` (`Epic E5`, `Workstream WS-4`, chủ trì: `ROLE-MODEL`, thẩm định: `ROLE-QA`, cập nhật hồ sơ: `ROLE-RUNTIME`)
- **Objective:** Chạy thực nghiệm đối kháng công bằng giữa `qwen3.5-9b-q6_k` và `mellum2.1-12b-thinking-q4_k_m` trên RTX 3060 12GB để đóng quyết định `DR-10` bằng bằng chứng định lượng.
- **Scope and expected outcome:** Xuất báo cáo `.audit/g3-benchmark-report.md` và `.audit/g3-benchmark-raw.json`, chọn model chiến thắng đạt chuẩn tốc độ và chất lượng gọi tool JSON, trỏ `/var/lib/local-ai/models/active-agent.gguf` vào model đó và khóa thông số cuối trong `profiles/agent.env`.
- **Technical implementation details:** Thực hiện chạy xen kẽ (interleaved) giữa hai ứng viên trong cùng điều kiện tải nền theo `benchmark-checklist`. Đo `pp512` và `tg128` ở `0k`, `4k`, `16k`, `32k` cùng 5 kịch bản gọi tool JSON đa tệp và đỉnh VRAM thực tế (`Dedicated` và `Shared Usage`). Tiêu chí bắt buộc vượt cổng `G3`: `tg128 >= 25 tok/s` tại ngữ cảnh `32k`, tỷ lệ JSON hợp lệ `100%` (`0` lỗi cú pháp, `0` rò `<think>` vào đối số tool), tổng VRAM tĩnh của tiến trình `<= 10.0 GiB` và mức tăng `Shared GPU Memory < 64 MiB`. Nếu ứng viên thắng cuộc cần cờ CLI ngoài danh sách mục 3.4 của RFC (ví dụ `--draft-mtp`), dừng lại lập `ACR-001` trình chủ dự án phê duyệt thay vì tự ý sửa `local-ai@.service`. Sau khi `ROLE-QA` xác nhận kết quả đạt cổng `G3`, `ROLE-MODEL` chạy `fetch-model.sh ... --activate-role agent` và `ROLE-RUNTIME` khóa giá trị cuối `LOCAL_AI_MIN_FREE_VRAM_MIB` trong `profiles/agent.env`.
- **Input and output:** Đầu vào là các tệp GGUF từ `T-205` và `benchmark.sh` từ `T-203`. Đầu ra là `.audit/g3-benchmark-report.md`, symlink `active-agent.gguf`, `profiles/agent.env` đã chốt cuối và bản ghi đóng `DR-10` trong `.audit/decisions.tsv`.
- **Dependencies:** `T-205`.
- **Files or components potentially affected:** `.audit/g3-benchmark-report.md`, `.audit/g3-benchmark-raw.json`, `/var/lib/local-ai/models/active-agent.gguf`, `profiles/agent.env`, `.audit/decisions.tsv`.
- **Required skills and tools:** `benchmark-checklist`, `principle-explain-the-number`, `principle-prove-it-works`, `nvidia-smi`.
- **Acceptance criteria:** Đủ 5 lượt lặp mỗi bên kèm trung vị, khoảng biến thiên và giải thích giới hạn vật lý (băng thông GDDR6 cho dense `Q6_K` so với băng thông tham số hoạt động MoE cho `Mellum2.1`); `ROLE-QA` xác nhận độc lập không có lỗi ẩn trong đầu ra JSON.
- **Test requirements:** Kiểm định đầy đủ 7 câu hỏi của `benchmark-checklist` bởi `ROLE-QA`.
- **Definition of Done:** Cổng `G3` đạt, `DR-10` đóng chính thức, hoàn tất cột mốc `M2`.
- **Estimated complexity:** `L` (60 đến 90 phút).
- **Parallelization eligibility:** Tuần tự bắt buộc (`Wave 2.5`, khóa độc quyền GPU RTX 3060 để số đo không bị nhiễu).

---

## Pha `P3`: Đóng gói dịch vụ `systemd`, điều khiển phiên On-Demand và Cổng `G4` (`M3`)

### `T-301` - Xây dựng cổng tiền kiểm `scripts/wsl/preflight.sh`
- **Unique task ID:** `T-301` (`Epic E6`, `Workstream WS-3`, chủ trì: `ROLE-RUNTIME`)
- **Objective:** Xây dựng cổng chặn fail-closed chạy tự động tại `ExecStartPre` trước mỗi lần `llama-server` khởi động theo `ADR-003`, `ADR-005` và mục 3.3, 5.3 của RFC.
- **Scope and expected outcome:** Tạo `scripts/wsl/preflight.sh <role>` thực thi dưới quyền user không đặc quyền `local-ai`, kiểm tra toàn diện cấu hình, mạng, tệp và VRAM, trả đúng mã thoát chuẩn hóa.
- **Technical implementation details:** Bật `set -euo pipefail`. Đọc `/etc/local-ai/<role>.env` (hỗ trợ biến môi trường `LOCAL_AI_CONFIG_DIR` để phục vụ mock test ngoại tuyến). Kiểm tra không tồn tại ký tự `\r` (có trả `12`), kiểm tra đầy đủ kiểu dữ liệu của 16 biến mục 5.3 RFC: `LOCAL_AI_ROLE` thuộc `{agent, fim}`, `LOCAL_AI_PORT` trong `1024..65535`, `LOCAL_AI_CTX_SIZE` chia hết cho `256` trong `4096..65536`, `LOCAL_AI_PARALLEL` thuộc `1..2`, `UBATCH <= BATCH`, `LOCAL_AI_CACHE_TYPE_K == V` thuộc `{f16, q8_0, q4_0}`, `LOCAL_AI_CACHE_RAM_MIB` thuộc `0..6144`, `LOCAL_AI_LOAD_MODE` thuộc `{auto, mmap, none, dio}`, `LOCAL_AI_MIN_FREE_VRAM_MIB >= 8500`, `LOCAL_AI_CORS_ORIGINS == "localhost"` (sai bất kỳ mục nào trả `12`). Kiểm tra cứng `LOCAL_AI_HOST == "127.0.0.1"`, cổng `LOCAL_AI_PORT` chưa ở trạng thái `LISTEN` trên `ss -H -tln` và `cloudflared.service` cùng `snap.ollama.listener.service` không `active` (vi phạm trả `11`). Kiểm tra quyền đọc `LOCAL_AI_MODEL_PATH` (bắt đầu bằng `/var/lib/local-ai/models/`) và `LOCAL_AI_API_KEY_FILE` (độ dài tối thiểu 32 ký tự sau khi cắt xuống dòng, sai trả `14`). Kiểm tra `[ -r /dev/dxg ] && [ -w /dev/dxg ]` và truy vấn `/usr/lib/wsl/lib/nvidia-smi --query-gpu=memory.free --format=csv,noheader,nounits` bảo đảm `free_mib >= LOCAL_AI_MIN_FREE_VRAM_MIB` (thiếu trả `10`).
- **Input and output:** Đầu vào là tên vai trò `<role>` và tệp `/etc/local-ai/<role>.env`. Đầu ra là dòng chẩn đoán ngắn gọn cho `journald` và mã thoát `0`, `10`, `11`, `12` hoặc `14`.
- **Dependencies:** `T-206`.
- **Files or components potentially affected:** `scripts/wsl/preflight.sh`.
- **Required skills and tools:** Bash, `ss`, `systemctl`, `nvidia-smi`, `principle-boundary-discipline`, `principle-type-system-discipline`.
- **Acceptance criteria:** Không bao giờ in giá trị nội dung `api.key` ra `stdout` hay `stderr`; chạy thành công dưới tài khoản không đặc quyền `local-ai`; bắt chính xác từng loại lỗi vào đúng mã thoát tương ứng.
- **Test requirements:** Kiểm thử ngoại tuyến toàn bộ 16 quy tắc biên trong `T-304` (`test-preflight-offline.sh`).
- **Definition of Done:** Vượt qua `bash -n` và đạt 100% ca test trong `test-preflight-offline.sh` tại `IC-3`.
- **Estimated complexity:** `M` (45 phút).
- **Parallelization eligibility:** Song song (`Wave 3.1`, chạy trong worktree riêng cùng `T-302`, `T-303`, `T-304`).

### `T-302` - Xây dựng `systemd/local-ai@.service` và `scripts/wsl/deploy-service.sh`
- **Unique task ID:** `T-302` (`Epic E6`, `Workstream WS-2`, chủ trì: `ROLE-INFRA`)
- **Objective:** Đóng gói đơn vị dịch vụ `systemd` cô lập theo vai trò với sandbox 5 lớp và viết công cụ triển khai lũy đẳng tài khoản hệ thống, khóa CSPRNG cùng phân quyền octal.
- **Scope and expected outcome:** Tạo `systemd/local-ai@.service` khớp chính xác mục 3.4 của RFC và `scripts/wsl/deploy-service.sh --role <agent|fim> --profile <path>` khớp mục 3.3, 4.2 của RFC.
- **Technical implementation details:** Ghi `systemd/local-ai@.service` với đầy đủ chỉ thị cô lập (`User=local-ai`, `Group=local-ai`, `SupplementaryGroups=video render`, `MemoryMax=12G`, `NoNewPrivileges=true`, `PrivateTmp=true`, `ProtectSystem=strict`, `ProtectHome=true`, `ReadOnlyPaths=/opt/local-ai /var/lib/local-ai/models /etc/local-ai`). Trong `deploy-service.sh`, kiểm tra quyền `root` (sai trả `14`), kiểm tra nhóm `video` và `render` tồn tại, tạo user hệ thống `local-ai` (`useradd --system --no-create-home --shell /usr/sbin/nologin local-ai`) nếu chưa có. Tạo `/etc/local-ai` (`0750 root:local-ai`). Nếu `/etc/local-ai/api.key` chưa tồn tại, sinh khóa ngẫu nhiên 32 byte dạng hex (64 ký tự) từ `/dev/urandom` (`head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n'`) với `umask 0027`, gán `chown root:local-ai` và `chmod 0640` (tuyệt đối không ghi đè nếu tệp khóa đã tồn tại và dài từ 32 ký tự trở lên). Sao chép nguyên tử `scripts/wsl/preflight.sh` vào `/opt/local-ai/scripts/preflight.sh` (`0755 root:root`, `RTD-03`), cài đặt `<profile>` vào `/etc/local-ai/<role>.env` (`0640 root:local-ai`), cài `local-ai@.service` vào `/etc/systemd/system/local-ai@.service` (`0644 root:root`), kiểm tra không chứa `\r` và chạy `systemctl daemon-reload`. Lưu ý theo `ADR-006` (On-Demand), không `systemctl enable` tự chạy lúc mở máy.
- **Input and output:** Đầu vào là `--role agent` và `--profile profiles/agent.env`. Đầu ra là cấu trúc dịch vụ hoàn chỉnh trong `/etc/local-ai/`, `/opt/local-ai/scripts/` và `/etc/systemd/system/`.
- **Dependencies:** `T-206`.
- **Files or components potentially affected:** `systemd/local-ai@.service`, `scripts/wsl/deploy-service.sh`.
- **Required skills and tools:** `systemd` sandboxing, Linux DAC permissions, CSPRNG `/dev/urandom`, `principle-make-operations-idempotent`.
- **Acceptance criteria:** Không bao giờ in khóa `api.key` ra màn hình khi khởi tạo; chạy lại lần hai giữ nguyên `api.key` cũ; quyền octal khớp chính xác bảng mục 4.2 của RFC.
- **Test requirements:** Kiểm tra cú pháp `systemd-analyze verify` và kiểm thử phân quyền tại `T-304`, `T-305`.
- **Definition of Done:** Vượt qua `bash -n`, kiểm tra tĩnh tại `IC-3` và triển khai sạch tại `T-305`.
- **Estimated complexity:** `M` (50 phút).
- **Parallelization eligibility:** Song song (`Wave 3.1`, chạy trong worktree riêng cùng `T-301`, `T-303`, `T-304`).

### `T-303` - Xây dựng `scripts/windows/start-session.ps1` và `scripts/windows/stop-session.ps1`
- **Unique task ID:** `T-303` (`Epic E7`, `Workstream WS-5`, chủ trì: `ROLE-API`)
- **Objective:** Cung cấp cặp lệnh PowerShell trên Windows điều khiển bật và tắt phiên làm việc Coding AI theo nhu cầu (`ADR-006`, `DR-09`) và thu hồi trọn vẹn VRAM.
- **Scope and expected outcome:** Tạo `scripts/windows/start-session.ps1 [-Role "agent"] [-TimeoutSec 60]` và `scripts/windows/stop-session.ps1 [-Role "agent"]` tuân thủ bảng mã thoát mục 3.2 của RFC.
- **Technical implementation details:**
  1. `start-session.ps1`: Nếu cổng `G1` (`T-110`) kết luận máy ảo tự tắt khi đóng shell, khởi tạo trước tiến trình nền ẩn `Start-Process wsl.exe -ArgumentList "-d Ubuntu -u local-ai -s /bin/sh -- -c `"exec sleep infinity`"" -WindowStyle Hidden -PassThru` và lưu PID vào `$env:LOCALAPPDATA\local-ai\session-$Role.pid` (`RTD-07`). Sau đó gọi `wsl.exe -d Ubuntu -u root -- systemctl start "local-ai@$Role.service"`. Nếu `systemctl start` thất bại hoặc unit rơi vào trạng thái `failed` trong lúc chờ, đọc `ExecMainStatus` / kết quả `preflight.sh` từ `systemctl show` để ánh xạ trả về đúng mã thoát `10`, `11`, `12` hoặc `14`. Lặp thăm dò `http://127.0.0.1:$Port/health` mỗi `500 ms` bằng `HttpClient` (timeout mỗi lần 2 giây, ép IPv4 `127.0.0.1`) tới khi nhận HTTP `200` với `{"status":"ok"}` thì in thời gian nạp và thoát `0`; quá `TimeoutSec` trả mã `13`.
  2. `stop-session.ps1`: Ghi nhận mức VRAM đang dùng trước khi dừng, gọi `wsl.exe -d Ubuntu -u root -- systemctl stop "local-ai@$Role.service"`, kết thúc tiến trình giữ phiên trong `session-$Role.pid` nếu có, chờ tối đa 10 giây xác nhận không còn tiến trình `llama-server` của vai trò đó, đọc lại `nvidia-smi.exe` in lượng VRAM đã giải phóng và thoát `0` (chạy khi dịch vụ đã tắt sẵn vẫn thoát `0` lũy đẳng).
- **Input and output:** Đầu vào là tham số `-Role`, `-TimeoutSec` và kết quả cổng `G1`. Đầu ra là trạng thái dịch vụ bật/tắt đã xác minh và mã thoát chuẩn (`0`, `10` đến `14`).
- **Dependencies:** `T-110`, `T-206`.
- **Files or components potentially affected:** `scripts/windows/start-session.ps1`, `scripts/windows/stop-session.ps1`.
- **Required skills and tools:** PowerShell 5.1+, `.NET HttpClient`, `wsl.exe`, `nvidia-smi.exe`, `principle-make-operations-idempotent`.
- **Acceptance criteria:** Không dùng bí danh `localhost`; ánh xạ trung thực mã lỗi của `preflight.sh` ra PowerShell; chạy `start-session.ps1` hai lần liên tiếp khi dịch vụ đã khỏe trả `0` dưới 1 giây; chạy `stop-session.ps1` hai lần liên tiếp đều thoát `0`.
- **Test requirements:** Kiểm thử cú pháp và giả lập HTTP `503`/`200` trong `T-304` (`test-session-scripts.ps1`), kiểm thử thực tế tại `T-306`.
- **Definition of Done:** Đạt 100% ca kiểm thử ngoại tuyến tại `IC-3` và chạy thực tế thành công tại cổng `G4`.
- **Estimated complexity:** `M` (50 phút).
- **Parallelization eligibility:** Song song (`Wave 3.1`, chạy trong worktree riêng cùng `T-301`, `T-302`, `T-304`).

### `T-304` - Xây dựng `scripts/windows/smoke-test.ps1` và bộ kiểm thử ngoại tuyến Pha 3
- **Unique task ID:** `T-304` (`Epic E7`, `Workstream WS-6`, chủ trì: `ROLE-QA`)
- **Objective:** Xây dựng công cụ kiểm thử tự động đầu cuối trên giao diện mạng Windows (`smoke-test.ps1`) cùng hai bộ unit test ngoại tuyến cho `preflight.sh` và cặp script phiên PowerShell.
- **Scope and expected outcome:** Tạo `scripts/windows/smoke-test.ps1 [-Port 9931]`, `tests/wsl/test-preflight-offline.sh` và `tests/windows/test-session-scripts.ps1`.
- **Technical implementation details:**
  1. `smoke-test.ps1`: Đọc khóa từ `/etc/local-ai/api.key` vào biến bộ nhớ qua `wsl.exe -d Ubuntu -u root -- cat /etc/local-ai/api.key` (`RTD-02`, không lưu đĩa, không in màn hình). Kiểm tra tuần tự 4 bài test của mục 3.3 RFC: (a) `Get-NetTCPConnection -LocalPort $Port -State Listen` chỉ có đúng `127.0.0.1` (phát hiện `0.0.0.0`, `::` hoặc IP LAN thì thoát `11`); (b) gọi `GET http://127.0.0.1:$Port/v1/models` không kèm khóa nhận đúng HTTP `401` (nếu nhận `200` thoát `11`); (c) gọi `GET /v1/models` và `POST /v1/chat/completions` kèm khóa Bearer xác nhận tồn tại `"id": "local-coder-agent"` và nhận phản hồi hợp lệ; (d) mở luồng `POST /v1/chat/completions` với `"stream": true`, `"max_tokens": 512`, đọc 5 dòng `data:` đầu tiên rồi gọi `$cts.Cancel()` ngắt kết nối TCP, kiểm tra trạng thái `/slots` (hoặc nhật ký `journalctl`) xác nhận slot giải phóng trở về rảnh trong dưới `500 ms`.
  2. `test-preflight-offline.sh`: Dựng thư mục cấu hình và script mock giả lập đủ các tình huống trả mã `0`, `10`, `11`, `12`, `14`.
  3. `test-session-scripts.ps1`: Kiểm tra AST PowerShell và chạy HTTP listener cục bộ trên cổng ngẫu nhiên giả lập `/health` trả `503` quá hạn -> mã `13`, và `503` chuyển sang `200` -> mã `0`.
- **Input and output:** Đầu vào là đặc tả mục 3.2, 3.3 và 5.3 của RFC. Đầu ra là 3 tệp kiểm thử tự động.
- **Dependencies:** `T-206`.
- **Files or components potentially affected:** `scripts/windows/smoke-test.ps1`, `tests/wsl/test-preflight-offline.sh`, `tests/windows/test-session-scripts.ps1`.
- **Required skills and tools:** PowerShell `.NET HttpClient` + `CancellationTokenSource`, Bash mocking, `principle-test-behavior-not-implementation`.
- **Acceptance criteria:** `smoke-test.ps1` ẩn hoàn toàn khóa Bearer trong mọi thông báo lỗi; kiểm tra đủ 4 điều kiện của RFC; các bài test ngoại tuyến chạy độc lập dưới 15 giây.
- **Test requirements:** Tự kiểm chứng qua cổng tích hợp `IC-3` (`T-305`).
- **Definition of Done:** Cả ba tệp vượt qua kiểm tra cú pháp tĩnh và chạy xanh tại `IC-3`.
- **Estimated complexity:** `M` (55 phút).
- **Parallelization eligibility:** Song song (`Wave 3.1`, chạy trong worktree riêng cùng `T-301`, `T-302`, `T-303`).

### `T-305` - Kiểm tra tích hợp `IC-3` và triển khai thực tế `deploy-service.sh`
- **Unique task ID:** `T-305` (`Epic E8`, `Workstream WS-2`, chủ trì: `ROLE-QA` cho `IC-3` và `ROLE-INFRA` cho triển khai)
- **Objective:** Hợp nhất 4 nhánh công việc của `Wave 3.1`, xác nhận 100% bài kiểm thử ngoại tuyến đạt yêu cầu rồi cài đặt đơn vị dịch vụ `local-ai@agent.service` vào WSL2 Ubuntu.
- **Scope and expected outcome:** Cổng `IC-3` xanh; tài khoản `local-ai`, khóa `/etc/local-ai/api.key` (`0640`), `/etc/local-ai/agent.env` (`0640`), `/opt/local-ai/scripts/preflight.sh` (`0755`) và `/etc/systemd/system/local-ai@.service` được cài đặt đúng quyền hạn.
- **Technical implementation details:** `ROLE-LEAD` hợp nhất các nhánh `Wave 3.1`, `ROLE-QA` thực thi `tests/wsl/test-preflight-offline.sh` và `tests/windows/test-session-scripts.ps1`. Sau khi cả hai thoát `0`, `ROLE-INFRA` chạy `wsl.exe -d Ubuntu -u root -- bash /mnt/f/huy/demo-llm-coding/scripts/wsl/deploy-service.sh --role agent --profile /mnt/f/huy/demo-llm-coding/profiles/agent.env`, chạy `systemd-analyze verify /etc/systemd/system/local-ai@agent.service` và chạy thử `deploy-service.sh` lần thứ hai để xác nhận mã băm SHA-256 của `/etc/local-ai/api.key` không bị thay đổi.
- **Input and output:** Đầu vào là kết quả `T-301`, `T-302`, `T-303`, `T-304`. Đầu ra là dịch vụ `local-ai@agent.service` đã đăng ký sẵn sàng trong `systemd`.
- **Dependencies:** `T-301`, `T-302`, `T-303`, `T-304`.
- **Files or components potentially affected:** `/etc/local-ai/*`, `/opt/local-ai/scripts/preflight.sh`, `/etc/systemd/system/local-ai@.service`.
- **Required skills and tools:** `systemd`, quản trị quyền tệp Linux, Bash, PowerShell.
- **Acceptance criteria:** `IC-3` đạt 100%; `stat` xác nhận đúng quyền `0750`/`0640`/`0755`; chạy lại `deploy-service.sh` bảo toàn nguyên vẹn khóa `api.key` hiện có.
- **Test requirements:** Chạy bộ test ngoại tuyến `IC-3` cộng kiểm tra `stat` và tính bất biến của `api.key`.
- **Definition of Done:** Dịch vụ sẵn sàng để bật phiên thử nghiệm tại cổng `G4`.
- **Estimated complexity:** `M` (30 phút).
- **Parallelization eligibility:** Tuần tự bắt buộc (`Wave 3.2`, thay đổi cấu hình `systemd` trên WSL2).

### `T-306` - Thực thi vòng đời On-Demand và nghiệm thu Cổng `G4` (`DR-11c`)
- **Unique task ID:** `T-306` (`Epic E8`, `Workstream WS-6`, chủ trì: `ROLE-QA`, kiểm toán: `ROLE-SEC`)
- **Objective:** Chứng minh toàn diện hoạt động của `start-session.ps1`, `smoke-test.ps1` và `stop-session.ps1` trên dịch vụ thật `local-ai@agent.service` và đóng ẩn số `DR-11c` (độ trễ hủy SSE qua `wslrelay.exe`).
- **Scope and expected outcome:** Cổng nghiệm thu `G4` đạt đầy đủ 4 tiêu chí bảo mật, giao thức, hủy luồng `< 500 ms` và thu hồi VRAM; lưu bằng chứng tại `.audit/verification-g4.log`.
- **Technical implementation details:**
  1. Chạy `powershell -ExecutionPolicy Bypass -File scripts/windows/start-session.ps1 -Role agent -TimeoutSec 60`, đo thời gian nạp model từ `ext4` lên RTX 3060.
  2. Chạy `powershell -ExecutionPolicy Bypass -File scripts/windows/smoke-test.ps1 -Port 9931`, thu thập kết quả kiểm tra socket `127.0.0.1:9931`, mã `401` khi thiếu khóa, phản hồi `200` của `local-coder-agent` và thời gian dừng giải mã thực tế sau khi hủy SSE.
  3. `ROLE-SEC` kiểm tra thêm header CORS với `Origin: https://evil.example`, kiểm tra `ss -tulpn` bên trong WSL2 và kiểm tra tiến trình chạy đúng dưới user `local-ai`.
  4. Chạy `powershell -ExecutionPolicy Bypass -File scripts/windows/stop-session.ps1 -Role agent`, xác minh VRAM trống trên `nvidia-smi.exe` quay về mức nền trước phiên.
- **Input and output:** Đầu vào là dịch vụ đã cài đặt ở `T-305`. Đầu ra là `.audit/verification-g4.log` và bản ghi đóng `DR-11c` trong `.audit/decisions.tsv`.
- **Dependencies:** `T-305`.
- **Files or components potentially affected:** `.audit/verification-g4.log`, `.audit/decisions.tsv`.
- **Required skills and tools:** PowerShell, `Get-NetTCPConnection`, `journalctl`, `nvidia-smi`, `principle-prove-it-works`.
- **Acceptance criteria:** `smoke-test.ps1` thoát mã `0`; thời gian dừng sinh mã khi hủy SSE qua `wslrelay.exe` dưới `500 ms`; không có socket nào ngoài `127.0.0.1:9931`; VRAM được trả lại đầy đủ sau khi dừng phiên.
- **Test requirements:** Thực thi trực tiếp toàn bộ chu trình dương tính và kiểm tra CORS/Auth âm tính.
- **Definition of Done:** Cổng `G4` đạt, hoàn tất cột mốc `M3`.
- **Estimated complexity:** `M` (35 phút).
- **Parallelization eligibility:** Tuần tự bắt buộc (`Wave 3.3`, chạy trực tiếp trên dịch vụ và GPU thật).

---

## Pha `P4`: Tích hợp Antigravity IDE, đặc tả Client Contract và Cổng `G5` (`M4`)

### `T-401` - Xây dựng `clients/antigravity/openvsx-setup.md` và `clients/antigravity/keybindings.sample.json`
- **Unique task ID:** `T-401` (`Epic E9`, `Workstream WS-5`, chủ trì: `ROLE-AGY`)
- **Objective:** Đóng gói hướng dẫn kết nối chuẩn xác cho Antigravity IDE `v2.8.0` qua các extension kho OpenVSX cùng bộ cấu hình gỡ xung đột phím tắt theo `ADR-007`.
- **Scope and expected outcome:** Tạo `clients/antigravity/openvsx-setup.md` (chế độ How-to theo chuẩn `technical-writing` và `unslop`) và `clients/antigravity/keybindings.sample.json`.
- **Technical implementation details:** Trong `openvsx-setup.md`, hướng dẫn cài đặt extension từ kho OpenVSX có sẵn trong Antigravity IDE (`Cline` `saoudrizwan.claude-dev`, `Roo Code` `RooVeterinaryInc.roo-cline` hoặc `Kilo Code` `kilocode.kilo-code`), thiết lập nhà cung cấp `OpenAI Compatible`, điền cứng Base URL `http://127.0.0.1:9931/v1` (giải thích lý do cấm dùng `localhost`), Model ID `local-coder-agent`, độ dài ngữ cảnh `32768` (hoặc giá trị chốt tại `G3`), và lệnh một dòng chép khóa từ `/etc/local-ai/api.key` vào clipboard Windows rồi xóa clipboard ngay sau khi dán vào ô `API Key` (`SecretStorage`) của extension (`RTD-02`). Trong `keybindings.sample.json`, định nghĩa các mục gỡ/đổi tổ hợp phím trùng với `google-antigravity` `v1.12.0` (`Ctrl+L`, `Ctrl+Shift+L`, `Alt+Enter`) dưới dạng JSON chuẩn hợp lệ (không dùng comment `//` nếu công cụ kiểm tra JSON nghiêm ngặt, hoặc cung cấp mảng JSON chuẩn để chép thẳng vào `keybindings.json` của người dùng, kèm hướng dẫn rõ mục dự phòng `Tab` cho v1.1 trong `openvsx-setup.md`).
- **Input and output:** Đầu vào là `ADR-007` và thông số cổng `G3`, `G4`. Đầu ra là `clients/antigravity/openvsx-setup.md` và `clients/antigravity/keybindings.sample.json`.
- **Dependencies:** `T-306`.
- **Files or components potentially affected:** `clients/antigravity/openvsx-setup.md`, `clients/antigravity/keybindings.sample.json`.
- **Required skills and tools:** Kỹ năng `technical-writing`, `unslop`, cấu hình VS Code / Antigravity IDE keybindings.
- **Acceptance criteria:** `python3 -m json.tool clients/antigravity/keybindings.sample.json` thoát `0`; tài liệu không chứa chuỗi `http://localhost:9931`; không yêu cầu sửa bất kỳ tệp nào trong thư mục cài đặt của Antigravity IDE.
- **Test requirements:** Kiểm tra cú pháp JSON tại `IC-4` và chạy thực nghiệm theo đúng từng bước hướng dẫn tại `T-404` (`G5`).
- **Definition of Done:** Cả hai tệp vượt qua kiểm tra `IC-4` và áp dụng thành công trên Antigravity IDE `v2.8.0`.
- **Estimated complexity:** `M` (35 phút).
- **Parallelization eligibility:** Song song (`Wave 4.1`, chạy trong worktree riêng cùng `T-402` và `T-403`).

### `T-402` - Xây dựng `clients/generic-openai/client-contract.md`
- **Unique task ID:** `T-402` (`Epic E9`, `Workstream WS-5`, chủ trì: `ROLE-API`)
- **Objective:** Tài liệu hóa hợp đồng HTTP API độc lập tại `http://127.0.0.1:9931` để bất kỳ công cụ CLI, SDK Python/TypeScript hoặc IDE cục bộ nào trong tương lai có thể tích hợp mà không phụ thuộc Antigravity IDE (`ADR-001`).
- **Scope and expected outcome:** Tạo `clients/generic-openai/client-contract.md` (chế độ Reference khô gọn theo chuẩn `technical-writing`).
- **Technical implementation details:** Mô tả chính xác 4 endpoint mục 3.1 của RFC (`GET /health`, `GET /v1/models`, `POST /v1/chat/completions`, `POST /v1/completions`), quy tắc địa chỉ IPv4 `127.0.0.1`, cơ chế truyền khóa `Authorization: Bearer <key>`, alias bất biến `local-coder-agent`, định dạng trường suy luận `reasoning_content`, hành vi ngắt kết nối TCP dừng giải mã, và các giới hạn hợp lệ trả mã `400` của `llama-server` (`tools` khác `"none"` kèm `response_format`/`json_schema`, hoặc `tools + stream + logprobs`). Đính kèm ví dụ lệnh PowerShell `Invoke-RestMethod` và `curl` đọc khóa trực tiếp trong bộ nhớ.
- **Input and output:** Đầu vào là mục 3.1 của RFC và hành vi đã xác minh ở cổng `G4`. Đầu ra là `clients/generic-openai/client-contract.md`.
- **Dependencies:** `T-306`.
- **Files or components potentially affected:** `clients/generic-openai/client-contract.md`.
- **Required skills and tools:** Kỹ năng `technical-writing`, `unslop`, chuẩn OpenAI HTTP API.
- **Acceptance criteria:** Mọi ví dụ lệnh trong tài liệu đều chạy thật trả HTTP `200` trên dịch vụ đang bật; không sử dụng dấu gạch ngang dài hay từ ngữ thừa theo `unslop`.
- **Test requirements:** Chạy kiểm chứng các đoạn lệnh mẫu trong bước `T-404`.
- **Definition of Done:** Tài liệu hoàn chỉnh, khớp 100% hành vi thực tế của `llama-server` `b12864`.
- **Estimated complexity:** `S` (25 phút).
- **Parallelization eligibility:** Song song (`Wave 4.1`, chạy trong worktree riêng cùng `T-401` và `T-403`).

### `T-403` - Biên soạn tài liệu vận hành tổng thể `README.md`
- **Unique task ID:** `T-403` (`Epic E9`, `Workstream WS-1`, chủ trì: `ROLE-LEAD`)
- **Objective:** Viết tài liệu cửa ngõ của kho mã `f:\huy\demo-llm-coding\README.md` giúp người vận hành nắm trọn quy trình bật/tắt phiên hằng ngày, cấu trúc hệ thống, chẩn đoán sự cố và khôi phục an toàn.
- **Scope and expected outcome:** Tạo `README.md` ngắn gọn, chính xác, khớp tuyệt đối với cây thư mục thực tế và các số đo đã khóa qua cổng `G1` đến `G4`.
- **Technical implementation details:** Bao gồm: (1) Tổng quan kiến trúc và sổ cái tài nguyên thực đo trên RTX 3060 12GB; (2) Quy trình sử dụng hằng ngày trong 3 lệnh (`start-session.ps1`, `smoke-test.ps1`, `stop-session.ps1`); (3) Bảng tra cứu 6 mã thoát chuẩn (`0`, `10` đến `14`) và cách xem nhật ký `journalctl -u local-ai@agent -n 50`; (4) Quy trình nâng cấp hoặc rollback phiên bản `llama.cpp` và model GGUF bằng thao tác đổi symlink nguyên tử; (5) Liên kết trực tiếp tới `openvsx-setup.md` và `client-contract.md`.
- **Input and output:** Đầu vào là toàn bộ kết quả thực thi từ Pha 1 đến Pha 3. Đầu ra là `README.md`.
- **Dependencies:** `T-306`.
- **Files or components potentially affected:** `README.md`.
- **Required skills and tools:** Kỹ năng `technical-writing`, `unslop`.
- **Acceptance criteria:** Mọi tên tệp, đường dẫn, cờ dòng lệnh và con số dung lượng trong `README.md` khớp 100% với trạng thái thật của kho mã; tuân thủ đầy đủ quy tắc `unslop`.
- **Test requirements:** Kiểm tra chéo toàn bộ đường dẫn tệp trong `IC-4`.
- **Definition of Done:** `README.md` được hợp nhất sạch tại `IC-4`.
- **Estimated complexity:** `M` (35 phút).
- **Parallelization eligibility:** Song song (`Wave 4.1`, chạy đồng thời với `T-401` và `T-402`).

### `T-404` - Tích hợp thực tế trên Antigravity IDE `v2.8.0` và nghiệm thu Cổng `G5`
- **Unique task ID:** `T-404` (`Epic E9`, `Workstream WS-6`, chủ trì: `ROLE-AGY` phối hợp `ROLE-QA` và `ROLE-SEC`)
- **Objective:** Thực hiện tích hợp đầu cuối vào Antigravity IDE `v2.8.0` và chứng minh hệ thống vận hành hoàn chỉnh dưới tác vụ lập trình thực tế với ranh giới mạng kín 100% trên `127.0.0.1`.
- **Scope and expected outcome:** Vượt cổng tích hợp `IC-4` và cổng nghiệm thu `G5`; lưu biên bản bằng chứng đầy đủ tại `.audit/verification-g5.log`.
- **Technical implementation details:**
  1. Hợp nhất `Wave 4.1` và kiểm tra cú pháp JSON/đường dẫn tài liệu (`IC-4`).
  2. Khởi động phiên qua `start-session.ps1`. Cấu hình extension OpenVSX tham chiếu trên Antigravity IDE `v2.8.0` theo đúng các bước trong `openvsx-setup.md` và áp dụng ánh xạ phím tắt từ `keybindings.sample.json`.
  3. Tạo một thư mục bài toán thử nghiệm tách biệt nằm trong `/Scratch` (ngoài kho dự án), giao tác vụ yêu cầu `local-coder-agent` đọc 2 tệp mã nguồn, phát hiện lỗi logic và dùng tool tạo bản vá sửa lỗi, sau đó kiểm tra tiếp thao tác bấm nút dừng suy luận giữa chừng trên giao diện extension.
  4. Trong suốt lúc model sinh mã và gọi tool, `ROLE-SEC` thu thập bảng `Get-NetTCPConnection -LocalPort 9931` trên Windows và `ss -tnp` trong WSL2 để xác nhận mọi kết nối chỉ đi giữa `127.0.0.1` (tiến trình Extension Host -> `wslrelay.exe` -> `llama-server`). Kết thúc bằng `stop-session.ps1`.
- **Input and output:** Đầu vào là kết quả `T-401`, `T-402`, `T-403`. Đầu ra là `.audit/verification-g5.log` và trạng thái hoàn tất cột mốc `M4`.
- **Dependencies:** `T-401`, `T-402`, `T-403`.
- **Files or components potentially affected:** Cấu hình người dùng của extension OpenVSX trong Antigravity IDE (có bản sao lưu cấu hình trước khi thử), `.audit/verification-g5.log`, `.audit/decisions.tsv`.
- **Required skills and tools:** Antigravity IDE `v2.8.0`, OpenVSX extension, `Get-NetTCPConnection`, `ss`, `principle-prove-it-works`.
- **Acceptance criteria:** Bản vá đa tệp được tạo và áp dụng thành công không lỗi JSON; thao tác dừng trên UI cắt luồng sinh token ngay lập tức; 0 kết nối mạng ra ngoài `127.0.0.1` từ tầng suy luận; không chạm tới tệp cài đặt lõi của Antigravity IDE.
- **Test requirements:** Kịch bản kiểm thử trực tiếp đầu cuối trên IDE cộng chụp ảnh bảng kết nối TCP.
- **Definition of Done:** Cổng `G5` được cả `ROLE-QA` và `ROLE-SEC` ký xác nhận `PASS`, hoàn tất `M4`.
- **Estimated complexity:** `M` (45 phút).
- **Parallelization eligibility:** Tuần tự bắt buộc (`Wave 4.2`, kiểm thử trực tiếp trên IDE và dịch vụ thật).

---

## Pha `P5`: Kiểm chứng độc lập toàn trình (`09. Independent Verification`) và trình duyệt Release Approval (`M5`)

### `T-501` - Kiểm toán bảo mật độc lập toàn hệ thống trước phát hành
- **Unique task ID:** `T-501` (`Epic E10`, `Workstream WS-6`, chủ trì: `ROLE-SEC`)
- **Objective:** Thực hiện cuộc kiểm toán bảo mật độc lập toàn diện trên kho mã, lịch sử Git, cấu hình WSL2 và dịch vụ `systemd` trước khi xin phê duyệt phát hành tại `Human Gate 2`.
- **Scope and expected outcome:** Xuất báo cáo `.audit/security-audit-release.md` chứng minh toàn bộ 5 lớp phòng vệ mục 4.1 và bảng phân quyền mục 4.2 của RFC được thực thi không sai sót.
- **Technical implementation details:** Triển khai trên một subagent độc lập không tham gia viết bất kỳ tệp mã nguồn nào. Kiểm tra: (1) quét biểu thức khóa bí mật trên toàn bộ cây Git, `git log -p` và `journalctl -u local-ai@agent` xác nhận 0 điểm rò rỉ; (2) kiểm tra `stat` quyền octal của `/etc/local-ai` (`0750`), `/etc/local-ai/api.key` (`0640`), `/etc/local-ai/agent.env` (`0640`), `/opt/local-ai` (`0755`); (3) kiểm tra `/proc/$(pidof llama-server)/cmdline` khi dịch vụ đang bật để chứng minh khóa không truyền qua cờ `--api-key` trực tiếp; (4) kiểm chứng thực tế sandbox `systemd` (`ProtectHome=true`, `ProtectSystem=strict`, `NoNewPrivileges=true`); (5) xác nhận `cloudflared.service`, `snap.ollama.listener.service` và `ssh.socket` vẫn ở trạng thái vô hiệu hóa.
- **Input and output:** Đầu vào là toàn bộ hệ thống sau cổng `G5` (`T-404`). Đầu ra là `.audit/security-audit-release.md`.
- **Dependencies:** `T-404`.
- **Files or components potentially affected:** `.audit/security-audit-release.md` (kiểm toán chỉ đọc đối với mã nguồn và cấu hình hệ thống).
- **Required skills and tools:** Kỹ năng `security-audit`, Linux DAC & `systemd` security analysis, `ss`, `Get-NetTCPConnection`.
- **Acceptance criteria:** 0 phát hiện mức Critical/High/Medium chưa xử lý; mọi bằng chứng đều trích dẫn lệnh thực chạy và đầu ra thực tế (đã che chuỗi khóa).
- **Test requirements:** Thực thi đầy đủ danh mục kiểm tra bảo mật 5 lớp trực tiếp trên máy.
- **Definition of Done:** `ROLE-SEC` kết luận `PASS` trong `.audit/security-audit-release.md`.
- **Estimated complexity:** `M` (35 phút).
- **Parallelization eligibility:** Chạy phần quét tĩnh song song ở đầu Pha 5 (`Wave 5.1`), sau đó bàn giao sang bước kiểm thử động `T-502`.

### `T-502` - Kiểm thử hồi quy Cold-Start, tính lũy đẳng và quy trình Rollback
- **Unique task ID:** `T-502` (`Epic E10`, `Workstream WS-6`, chủ trì: `ROLE-QA`)
- **Objective:** Chứng minh toàn bộ hệ thống khởi động sạch từ trạng thái nguội, mọi script cài đặt đều lũy đẳng tuyệt đối khi chạy lại và cơ chế Rollback nguyên tử hoạt động đúng như thiết kế.
- **Scope and expected outcome:** Xuất báo cáo tổng hợp `.audit/independent-verification-report.md` xác nhận toàn bộ tầng Build/Script, Unit Tests, Performance và Rollback đạt chuẩn giai đoạn `09. Independent Verification`.
- **Technical implementation details:**
  1. Chạy lại toàn bộ các suite unit test ngoại tuyến (`test-phase1-offline.sh`, `test-phase2-offline.sh`, `test-preflight-offline.sh`, `test-session-scripts.ps1`) bảo đảm 0 hồi quy.
  2. Thực hiện `wsl.exe --shutdown`, chờ 10 giây để mô phỏng khởi động nguội hoàn toàn.
  3. Chạy tuần tự `update-wslconfig.ps1 -CheckOnly`, `sanitize-wsl.sh --check`, `install-runtime.sh`, `fetch-model.sh` và `deploy-service.sh`, chứng minh tất cả đều thoát `0` nhanh chóng và mã băm SHA-256 của `/etc/local-ai/api.key` không đổi.
  4. Kiểm chứng quy trình Rollback symlink: đổi thử `/var/lib/local-ai/models/active-agent.gguf` sang ứng viên thứ hai, bật phiên kiểm tra `/v1/models` và `/health 200`, sau đó đổi nguyên tử quay về model chính thức của cổng `G3`.
  5. Chạy chu trình cuối `start-session.ps1` -> `smoke-test.ps1` -> `stop-session.ps1` xác nhận thu hồi VRAM sạch 100%.
- **Input and output:** Đầu vào là hệ thống đã qua `T-404` và `T-501`. Đầu ra là `.audit/independent-verification-report.md`.
- **Dependencies:** `T-404`, `T-501`.
- **Files or components potentially affected:** `.audit/independent-verification-report.md`.
- **Required skills and tools:** PowerShell, Bash, WSL2, `nvidia-smi`, `principle-prove-it-works`, `principle-make-operations-idempotent`.
- **Acceptance criteria:** Mọi suite ngoại tuyến và trực tuyến đều thoát `0`; thao tác đổi và khôi phục symlink diễn ra nguyên tử không làm hỏng cấu hình; VRAM cuối phiên trở về mức nền.
- **Test requirements:** Thực thi toàn trình Cold-Start đến Shutdown không bỏ bước.
- **Definition of Done:** `ROLE-QA` ký xác nhận `VERIFIED` cho toàn bộ các hạng mục trong `.audit/independent-verification-report.md`.
- **Estimated complexity:** `M` (40 phút).
- **Parallelization eligibility:** Tuần tự bắt buộc (`Wave 5.2`, thực hiện `wsl --shutdown` và kiểm thử toàn hệ thống).

### `T-503` - Đối chiếu chéo nhật ký quyết định và trình duyệt Human Gate 2 (`10. Release Approval`)
- **Unique task ID:** `T-503` (`Epic E10`, `Workstream WS-1`, chủ trì: `ROLE-LEAD`)
- **Objective:** Kiểm tra tính trung thực của nhật ký `.audit/decisions.tsv` bằng một mô hình đánh giá độc lập theo quy trình `show-me-your-work`, cập nhật `IMPLEMENTATION_STATUS.md` và lập hồ sơ trình chủ dự án phê duyệt phát hành v1.
- **Scope and expected outcome:** Nhật ký quyết định được kiểm chứng không có điểm mù, kho Git sạch tuyệt đối chỉ chứa các tệp thuộc thiết kế đã duyệt, sẵn sàng dừng tại **Human Gate 2 (`10. Release Approval`)**.
- **Technical implementation details:** Đối chiếu toàn bộ các dòng trong `.audit/decisions.tsv` với lịch sử phiên chạy thật theo mục "Audit the log against the transcript" của `show-me-your-work`. Khởi chạy một subagent rà soát độc lập trên mô hình khác họ (hoặc vai trò kiểm định độc lập theo `pstack-models.md`) đọc `.audit/decisions.tsv`, `.audit/independent-verification-report.md` và `.audit/security-audit-release.md` để xuất mục `Attention`. Cập nhật trạng thái `100% Verified` cho `M1` đến `M5` trong `IMPLEMENTATION_STATUS.md`, kiểm tra `git status` và `git diff` bảo đảm không dính tệp rác hay khóa bí mật.
- **Input and output:** Đầu vào là báo cáo từ `T-501` và `T-502`. Đầu ra là `IMPLEMENTATION_STATUS.md` hoàn chỉnh và tờ trình **Human Gate 2**.
- **Dependencies:** `T-501`, `T-502`.
- **Files or components potentially affected:** `IMPLEMENTATION_STATUS.md`, `.audit/decisions.tsv`.
- **Required skills and tools:** Kỹ năng `show-me-your-work`, `unslop`, Git.
- **Acceptance criteria:** Mọi dòng quyết định trong `.audit/decisions.tsv` đều trỏ tới bằng chứng có thật; `git status` không có tệp nhạy cảm hay tệp ngoài danh mục; mục `Attention` của subagent rà soát được trình bày minh bạch cho chủ dự án.
- **Test requirements:** Kiểm tra đối chiếu nhật ký và `git status --ignored`.
- **Definition of Done:** Cổng `V-FINAL` đóng thành công, dự án dừng đúng tại **Human Gate 2 (`10. Release Approval`)** chờ quyết định của chủ dự án.
- **Estimated complexity:** `S` (25 phút).
- **Parallelization eligibility:** Tuần tự (`Wave 5.3`, bước khóa sổ cuối cùng trước `Human Gate 2`).
