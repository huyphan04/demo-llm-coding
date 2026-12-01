# Phân công Agent chuyên trách (Agent Assignments): Local AI System

**Mục tiêu.** Định nghĩa trách nhiệm chuyên môn, quyền sở hữu tệp độc quyền, mô hình thực thi theo `pstack-models.md` và quy tắc bàn giao cho 8 vai trò Agent tham gia giai đoạn `08. Implementation` và `09. Independent Verification`.

**Nguyên tắc cốt lõi.** Áp dụng nguyên tắc `principle-separate-before-serializing-shared-state`: mỗi tệp trong kho mã nguồn chỉ có **đúng một vai trò Agent có quyền ghi**. Các tác vụ viết mã chạy song song bắt buộc cô lập trên các worktree riêng (`Workspace: "share"`), còn mọi thao tác chạm vào máy ảo WSL2, `.wslconfig` hoặc GPU RTX 3060 bắt buộc chạy tuần tự trên nhánh chính sau khi qua cổng kiểm thử ngoại tuyến.

---

## 1. Hồ sơ 8 vai trò chuyên trách

### 1.1 Technical Lead / Orchestrator (`ROLE-LEAD`)
- **Trách nhiệm chính:** Điều phối toàn bộ lộ trình 5 pha, khởi tạo khung dự án, quản lý hợp nhất nhánh tại các điểm tích hợp (`IC-1` đến `IC-4`), ghi nhật ký quyết định `.audit/decisions.tsv`, soạn thảo `README.md`, xử lý yêu cầu thay đổi kiến trúc (`ACR`) nếu phát sinh và trình hồ sơ tại các cổng phê duyệt của chủ dự án.
- **Tệp sở hữu độc quyền (Quyền ghi):** `.gitignore`, `.gitattributes`, `README.md`, 7 tài liệu quản trị kế hoạch (`IMPLEMENTATION_PLAN.md`, `WORK_BREAKDOWN_STRUCTURE.md`, `TASKS.md`, `DEPENDENCY_MAP.md`, `AGENT_ASSIGNMENTS.md`, `TEST_STRATEGY.md`, `IMPLEMENTATION_STATUS.md`) và `.audit/decisions.tsv`.
- **Tệp cấm sửa:** Toàn bộ script trong `scripts/`, `systemd/`, `manifest/`, `profiles/`, `clients/`, `tests/` và bản [architecture_rfc.md](file:///C:/Users/huyquoc/.gemini/antigravity/brain/d15666ae-e530-45cc-8353-1c9e867a9f54/architecture_rfc.md) đã khóa.
- **Danh sách Task chủ trì:** `T-101`, `T-403`, `T-503` (và điều phối cổng `IC-1` đến `IC-4`).
- **Cấu hình Agent trong Antigravity:** Phiên điều phối chính (`Parent Session`, mô hình `pro` / `inherit`).

### 1.2 Infrastructure Engineer (`ROLE-INFRA`)
- **Trách nhiệm chính:** Xây dựng và thực thi lũy đẳng quy trình chuẩn hóa `.wslconfig`, kiểm toán cùng vệ sinh các daemon nền trong WSL2 Ubuntu theo `DR-08`, đóng gói đơn vị dịch vụ `systemd/local-ai@.service` với sandbox 5 lớp và triển khai quyền hệ thống tệp cùng khóa CSPRNG qua `deploy-service.sh`.
- **Tệp sở hữu độc quyền (Quyền ghi):** `scripts/windows/update-wslconfig.ps1`, `scripts/wsl/sanitize-wsl.sh`, `systemd/local-ai@.service`, `scripts/wsl/deploy-service.sh`.
- **Tài nguyên hệ thống được cấp quyền thay đổi (chỉ trong khung tuần tự):** `C:\Users\huyquoc\.wslconfig` (kèm `.bak`), `/var/backups/local-ai/`, `/etc/local-ai/` (thư mục, `api.key`, bản sao `<role>.env`), `/opt/local-ai/scripts/preflight.sh` (chép từ bản của `ROLE-RUNTIME`) và `/etc/systemd/system/local-ai@.service`.
- **Danh sách Task chủ trì:** `T-104`, `T-105`, `T-108`, `T-302`, `T-305`.
- **Cấu hình Agent trong Antigravity:** `TypeName: "self"`, `Model: "pro"` (tác vụ bảo mật hệ thống và `systemd` đòi hỏi độ chính xác cao), `Workspace: "share"` khi viết script và `Workspace: "inherit"` khi thực thi tuần tự.

### 1.3 `llama.cpp` Runtime Engineer (`ROLE-RUNTIME`)
- **Trách nhiệm chính:** Quản lý phiên bản nhị phân `llama.cpp` `b12864` (`ubuntu-cuda-13.5-x64`), xác minh liên kết thư viện động CUDA 13.5 qua `/dev/dxg`, xây dựng cổng chặn fail-closed `preflight.sh` và quản lý tham số chạy trong `profiles/agent.env` cùng `profiles/fim.env.example`.
- **Tệp sở hữu độc quyền (Quyền ghi):** `manifest/runtime.lock.json`, `scripts/wsl/install-runtime.sh`, `scripts/wsl/preflight.sh`, `profiles/agent.env`, `profiles/fim.env.example`.
- **Tài nguyên hệ thống được cấp quyền thay đổi (chỉ trong khung tuần tự):** `/opt/local-ai/releases/<tag>` và symlink `/opt/local-ai/current`.
- **Danh sách Task chủ trì:** `T-102`, `T-106`, `T-109`, `T-202`, `T-301` (cùng bước khóa tham số cuối vào `profiles/agent.env` tại `T-206.3`).
- **Cấu hình Agent trong Antigravity:** `TypeName: "self"`, `Model: "pro"`, `Workspace: "share"` khi viết mã và `Workspace: "inherit"` ở bước cài đặt tuần tự.

### 1.4 Model Evaluation Engineer (`ROLE-MODEL`)
- **Trách nhiệm chính:** Duy trì sổ đăng ký trọng số `manifest/models.lock.json`, xây dựng công cụ tải nguyên tử `fetch-model.sh` kiểm tra giấy phép OSI và `sha256sum`, xây dựng khung đo kiểm `benchmark.sh` (tốc độ `llama-bench` và độ chính xác gọi hàm JSON đa tệp) và thực thi đối kháng chọn model ở cổng `G3` (`DR-10`).
- **Tệp sở hữu độc quyền (Quyền ghi):** `manifest/models.lock.json`, `scripts/wsl/fetch-model.sh`, `scripts/wsl/benchmark.sh`, `.audit/g3-benchmark-report.md`, `.audit/g3-benchmark-raw.json`.
- **Tài nguyên hệ thống được cấp quyền thay đổi (chỉ trong khung tuần tự):** `/var/lib/local-ai/models/*.gguf` và symlink `/var/lib/local-ai/models/active-agent.gguf`.
- **Danh sách Task chủ trì:** `T-103`, `T-201`, `T-203`, `T-205`, `T-206`.
- **Cấu hình Agent trong Antigravity:** `TypeName: "self"`, `Model: "pro"` (theo dòng `perf-issue: pro` và `judgment and prose: pro` trong `pstack-models.md`).

### 1.5 API / Backend Engineer (`ROLE-API`)
- **Trách nhiệm chính:** Xây dựng cặp công cụ điều khiển vòng đời theo phiên làm việc `start-session.ps1` và `stop-session.ps1` trên Windows PowerShell (`ADR-006`), xử lý thăm dò `/health`, quản lý tiến trình giữ phiên nền nếu cổng `G1` yêu cầu và biên soạn hợp đồng tích hợp HTTP OpenAI chuẩn cho các client tương lai (`ADR-001`).
- **Tệp sở hữu độc quyền (Quyền ghi):** `scripts/windows/start-session.ps1`, `scripts/windows/stop-session.ps1`, `clients/generic-openai/client-contract.md`.
- **Tài nguyên hệ thống được cấp quyền thay đổi:** Tệp PID phiên cục bộ tại `$env:LOCALAPPDATA\local-ai\session-agent.pid` (nằm ngoài kho Git).
- **Danh sách Task chủ trì:** `T-303`, `T-402`.
- **Cấu hình Agent trong Antigravity:** `TypeName: "self"`, `Model: "flash"` cho tài liệu hợp đồng chuẩn hoặc `"pro"` cho điều khiển tiến trình xuyên biên Windows-WSL2, `Workspace: "share"`.

### 1.6 Antigravity Integration Engineer (`ROLE-AGY`)
- **Trách nhiệm chính:** Đóng gói quy trình kết nối không xâm lấn giữa Antigravity IDE `v2.8.0` và `http://127.0.0.1:9931/v1` qua các extension kho OpenVSX (`Cline`, `Roo Code`, `Kilo Code`) với alias cố định `local-coder-agent`, nạp khóa vào `SecretStorage` an toàn và giải quyết triệt để các tổ hợp phím tắt đụng độ (`ADR-007`).
- **Tệp sở hữu độc quyền (Quyền ghi):** `clients/antigravity/openvsx-setup.md`, `clients/antigravity/keybindings.sample.json`.
- **Ràng buộc nghiêm ngặt:** Cấm chỉnh sửa bất kỳ tệp cài đặt lõi nào của Antigravity IDE trong `C:\Users\huyquoc\AppData\Local\Programs\Antigravity IDE\`.
- **Danh sách Task chủ trì:** `T-401` và phối hợp kịch bản tích hợp tại `T-404`.
- **Cấu hình Agent trong Antigravity:** `TypeName: "self"`, `Model: "flash"`, `Workspace: "share"`.

### 1.7 QA / Test Engineer (`ROLE-QA`)
- **Trách nhiệm chính:** Thiết kế toàn bộ bộ kiểm thử đơn vị ngoại tuyến (kiểm tra mã thoát `0`, `10` đến `14` mà không cần sửa hệ thống thật), xây dựng `scripts/windows/smoke-test.ps1` và thực thi kiểm chứng độc lập tại toàn bộ 5 cổng nghiệm thu (`G1` đến `G5`) cùng pha `09. Independent Verification`.
- **Tệp sở hữu độc quyền (Quyền ghi):** `scripts/windows/smoke-test.ps1`, `tests/wsl/test-phase1-offline.sh`, `tests/wsl/test-phase2-offline.sh`, `tests/wsl/test-preflight-offline.sh`, `tests/windows/test-session-scripts.ps1`, `.audit/verification-g1.log` đến `.audit/verification-g5.log` và `.audit/independent-verification-report.md`.
- **Nguyên tắc độc lập:** `ROLE-QA` tuyệt đối không viết bất kỳ script vận hành sản xuất nào mà mình chịu trách nhiệm nghiệm thu.
- **Danh sách Task chủ trì:** `T-107`, `T-110`, `T-111`, `T-204`, `T-304`, `T-306`, `T-404` (đồng kiểm chứng), `T-502`.
- **Cấu hình Agent trong Antigravity:** `TypeName: "self"`, `Model: "pro"` (theo dòng `swarm workers: pro` dùng cho verification trong `pstack-models.md`).

### 1.8 Security Reviewer (`ROLE-SEC`)
- **Trách nhiệm chính:** Thực hiện kiểm toán bảo mật chỉ đọc độc lập xuyên suốt các pha: xác nhận triệt tiêu dịch vụ rò rỉ mạng (`cloudflared`, `ssh.socket`), kiểm tra bảng socket chỉ mở `127.0.0.1:9931`, xác minh quyền octal của `/etc/local-ai/api.key` (`0640`), kiểm tra cấu hình sandbox `systemd`, kiểm chứng khóa CORS và quét rò rỉ bí mật trên toàn bộ kho Git cùng `journald`.
- **Tệp sở hữu độc quyền (Quyền ghi duy nhất cho biên bản kiểm toán):** `.audit/security-audit-phase1.md`, `.audit/security-audit-release.md`.
- **Ràng buộc nghiêm ngặt:** Không có quyền sửa bất kỳ tệp mã nguồn, cấu hình hay dịch vụ nào. Ở Pha `P5` (`T-501`), bắt buộc chạy trên subagent độc lập không tham gia viết mã.
- **Danh sách Task chủ trì:** Kiểm toán độc lập tại `T-108`, `T-306`, `T-404` và chủ trì `T-501`.
- **Cấu hình Agent trong Antigravity:** `TypeName: "self"` (cần `run_command` chỉ đọc để chạy `ss`, `stat`, `Get-NetTCPConnection`, cấm ghi mã nguồn trong Prompt), `Model: "pro"`.

---

## 2. Ma trận ánh xạ quyền sở hữu tệp độc quyền (Zero-Overlap File Matrix)

| Đường dẫn tệp trong `f:\huy\demo-llm-coding` | Chủ sở hữu ghi duy nhất | Các vai trò chỉ đọc | Task tạo / cập nhật |
| :--- | :--- | :--- | :--- |
| `.gitignore`, `.gitattributes` | `ROLE-LEAD` | Tất cả | `T-101` |
| `README.md` | `ROLE-LEAD` | Tất cả | `T-403` |
| `IMPLEMENTATION_PLAN.md` và 6 tài liệu kế hoạch | `ROLE-LEAD` | Tất cả | Giai đoạn `07`, `T-503` |
| `manifest/runtime.lock.json` | `ROLE-RUNTIME` | `ROLE-QA`, `ROLE-SEC`, `ROLE-LEAD` | `T-102` |
| `manifest/models.lock.json` | `ROLE-MODEL` | `ROLE-QA`, `ROLE-SEC`, `ROLE-LEAD` | `T-103` |
| `profiles/agent.env` | `ROLE-RUNTIME` | `ROLE-INFRA`, `ROLE-MODEL`, `ROLE-QA`, `ROLE-SEC` | `T-202`, `T-206` |
| `profiles/fim.env.example` | `ROLE-RUNTIME` | `ROLE-AGY`, `ROLE-QA` | `T-202` |
| `systemd/local-ai@.service` | `ROLE-INFRA` | `ROLE-RUNTIME`, `ROLE-QA`, `ROLE-SEC` | `T-302` |
| `scripts/wsl/sanitize-wsl.sh` | `ROLE-INFRA` | `ROLE-QA`, `ROLE-SEC` | `T-105` |
| `scripts/wsl/install-runtime.sh` | `ROLE-RUNTIME` | `ROLE-QA`, `ROLE-SEC` | `T-106` |
| `scripts/wsl/fetch-model.sh` | `ROLE-MODEL` | `ROLE-QA`, `ROLE-SEC` | `T-201` |
| `scripts/wsl/deploy-service.sh` | `ROLE-INFRA` | `ROLE-QA`, `ROLE-SEC` | `T-302` |
| `scripts/wsl/preflight.sh` | `ROLE-RUNTIME` | `ROLE-INFRA`, `ROLE-QA`, `ROLE-SEC` | `T-301` |
| `scripts/wsl/benchmark.sh` | `ROLE-MODEL` | `ROLE-QA`, `ROLE-RUNTIME` | `T-203` |
| `scripts/windows/update-wslconfig.ps1` | `ROLE-INFRA` | `ROLE-QA`, `ROLE-SEC` | `T-104` |
| `scripts/windows/start-session.ps1` | `ROLE-API` | `ROLE-QA`, `ROLE-AGY` | `T-303` |
| `scripts/windows/stop-session.ps1` | `ROLE-API` | `ROLE-QA`, `ROLE-AGY` | `T-303` |
| `scripts/windows/smoke-test.ps1` | `ROLE-QA` | `ROLE-API`, `ROLE-SEC`, `ROLE-LEAD` | `T-304` |
| `clients/antigravity/openvsx-setup.md` | `ROLE-AGY` | `ROLE-QA`, `ROLE-LEAD` | `T-401` |
| `clients/antigravity/keybindings.sample.json` | `ROLE-AGY` | `ROLE-QA`, `ROLE-LEAD` | `T-401` |
| `clients/generic-openai/client-contract.md` | `ROLE-API` | `ROLE-QA`, `ROLE-LEAD` | `T-402` |
| `tests/wsl/*.sh`, `tests/windows/*.ps1` | `ROLE-QA` | `ROLE-LEAD` | `T-107`, `T-204`, `T-304` |
| `.audit/security-audit-*.md` | `ROLE-SEC` | `ROLE-LEAD` | `T-108`, `T-501` |

---

## 3. Quy tắc khởi chạy và bàn giao giữa các Agent (`poteto-mode`)

1. **Dòng mở đầu bắt buộc trong mọi Prompt của Subagent:** Mọi lệnh `invoke_subagent` đều mở đầu bằng chỉ thị `Read C:\Users\huyquoc\.gemini\config\plugins\pstack\skills\poteto-mode\worker.md before anything else.` kèm đường dẫn tuyệt đối tới `poteto-mode\SKILL.md` và mục tiêu ngắn gọn của dự án.
2. **Cô lập nhánh làm việc khi chạy song song:** Trong các đợt song song (`Wave 1.1`, `Wave 1.2`, `Wave 2.1`, `Wave 3.1`, `Wave 4.1`), mỗi Agent nhận một worktree riêng (`Workspace: "share"`), chỉ tạo hoặc sửa đúng tệp nằm trong danh sách sở hữu của Task đó và không chạy bất kỳ lệnh thay đổi trạng thái WSL2 hay GPU nào.
3. **Kiểm tra hợp nhất bởi `ROLE-LEAD`:** Trước khi gộp bất kỳ worktree nào về `main`, `ROLE-LEAD` kiểm tra `git diff --name-only` xác nhận Agent không chạm sang tệp ngoài phạm vi, kiểm tra kết thúc dòng `LF`/`CRLF` và giao `ROLE-QA` chạy cổng tích hợp ngoại tuyến (`IC-1` đến `IC-4`).
4. **Cấm tự đóng cổng chất lượng:** Không một Agent viết mã nào (`ROLE-INFRA`, `ROLE-RUNTIME`, `ROLE-MODEL`, `ROLE-API`, `ROLE-AGY`) được phép tự tuyên bố hoàn thành một pha. Mọi cổng nghiệm thu (`G1` đến `G5` và `V-FINAL`) bắt buộc có biên bản đo thực tế từ `ROLE-QA` và xác nhận bảo mật từ `ROLE-SEC` tại các cổng mạng/phân quyền tương ứng.
