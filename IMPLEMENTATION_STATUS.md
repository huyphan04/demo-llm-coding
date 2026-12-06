# Bảng theo dõi trạng thái triển khai (Implementation Status): Local AI System

**Cập nhật lần cuối.** `2026-12-06`
**Giai đoạn hiện tại.** `08. Implementation` — **Pha `P4` (`T-401` đến `T-404`, Cột mốc `M4`) HOÀN TẤT** (DỪNG BÁO CÁO SAU CỔNG `G5` TRƯỚC KHI SANG `P5`)
**Trạng thái mã nguồn & hệ thống.** Hoàn thành `27/30` Task (`90.0%`, trọn vẹn Pha `P1`, `P2`, `P3` và `P4`): hợp nhất `Wave 4.1` (`clients/antigravity/openvsx-setup.md`, `clients/antigravity/keybindings.sample.json`, `clients/generic-openai/client-contract.md`, `README.md`), vượt cổng `IC-4` (`23/23` xanh trong `tests/windows/test-ic4-docs.ps1`, đủ `20/20` tệp cây 5.5 RFC, `ConvertFrom-Json` & `python3 -m json.tool` thoát `0`, `0` liên kết `brain/`), kiểm chứng sống 4 endpoint `client-contract.md` (`HTTP 200`), và vượt cổng `G5` trên Antigravity IDE `v2.8.0` + `Cline 4.1.25` (model `local-coder-agent`, bản vá 2 tệp đạt `OK: total=198.0`, hủy stream dừng slot `0` sau `26.8 ms`, phím tắt gốc không bị đè, bảng kết nối chỉ có `127.0.0.1:9931`, `stop-session.ps1` giải phóng `7273 MiB` VRAM). Không phát sinh ACR (`0` ACR).

---

## 1. Tiến độ theo Vòng đời Dự án (Software Factory Lifecycle)

| Bước | Giai đoạn | Trạng thái | Sản phẩm bàn giao / Ghi chú |
| :--- | :--- | :--- | :--- |
| `01` | Project Initiation | `DONE` | Khởi tạo yêu cầu và ràng buộc cốt lõi của dự án. |
| `02` | Investigation | `DONE` | [investigation_report.md](file:///C:/Users/huyquoc/.gemini/antigravity/brain/d15666ae-e530-45cc-8353-1c9e867a9f54/investigation_report.md) (Chỉ đọc). |
| `03` | Independent Review | `DONE` | [investigation_review.md](file:///C:/Users/huyquoc/.gemini/antigravity/brain/d15666ae-e530-45cc-8353-1c9e867a9f54/investigation_review.md) (`READY WITH CONDITIONS`). |
| `04` | Interrogation | `DONE` | [interrogation_decisions.md](file:///C:/Users/huyquoc/.gemini/antigravity/brain/d15666ae-e530-45cc-8353-1c9e867a9f54/interrogation_decisions.md) (`DR-01` đến `DR-09` đã khóa). |
| `05` | Architecture RFC | `DONE` | [architecture_rfc.md](file:///C:/Users/huyquoc/.gemini/antigravity/brain/d15666ae-e530-45cc-8353-1c9e867a9f54/architecture_rfc.md) (`ADR-001` đến `ADR-007` giữ nguyên không sửa đổi). |
| `06` | Architecture Approval (Human Gate 1) | `APPROVED` | Chủ dự án đã phê duyệt kiến trúc và cho phép chuyển sang lập kế hoạch triển khai. |
| `07` | Implementation Planning | `APPROVED` | Chủ dự án phê duyệt bộ Kế hoạch Triển khai v1 ngày `2026-12-05`. |
| **`08`** | **Implementation** | **`IN PROGRESS (M4 DONE)`** | Hoàn tất trọn vẹn Pha `P1` (`T-101` đến `T-111`, `M1`), Pha `P2` (`T-201` đến `T-206`, `M2`), Pha `P3` (`T-301` đến `T-306`, `M3`) và Pha `P4` (`T-401` đến `T-404`, `M4`); dừng báo cáo sau cổng `G5` chờ lệnh sang Pha `P5`. |
| `09` | Independent Verification | `NOT STARTED` | Tương ứng Pha `P5` (`T-501` đến `T-503`). |
| `10` | Release Approval (Human Gate 2) | `NOT STARTED` | Mở sau khi hoàn tất `V-FINAL` của Pha `P5`. |
| `11` | Release & Deployment | `NOT STARTED` | Đóng gói phát hành v1 chính thức sau `Human Gate 2`. |
| `12` | Operations & Maintenance | `NOT STARTED` | Vận hành hằng ngày và lộ trình mở rộng v1.1 (FIM `:9932`), v1.2 (CMake `SM 86`). |

---

## 2. Trạng thái Cột mốc và Cổng chất lượng (Milestones & Gates)

| Mã | Hạng mục | Pha | Chủ trì xác nhận | Trạng thái | Bằng chứng nghiệm thu |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `IC-1` | Cổng tích hợp ngoại tuyến Pha 1 | `P1` | `ROLE-QA` | `PASS` | `tests/wsl/test-phase1-offline.sh` (`69/69` xanh, thoát `0`, `0` byte `\r`, commit `e7431a1`) |
| `G1` | Cổng vòng đời nhàn rỗi WSL2 90 giây (`DR-11a`) | `P1` | `ROLE-QA` | `PASS` | `.audit/verification-g1.log` (`123.224s`, `VM_PERSISTED`, `KeepAliveMode=disabled`) |
| `G2` | Cổng biên OOM `/dev/dxg` WDDM (`DR-11b`) | `P1` | `ROLE-QA` | `PASS` | `.audit/verification-g2.log` (`WDDM_SYSMEM_SPILL`, `LOCAL_AI_MIN_FREE_VRAM_MIB=9664`) |
| **`M1`** | **Cột mốc 1: Hạ tầng WSL2 & Runtime sẵn sàng** | **`P1`** | **`ROLE-LEAD`** | **`DONE`** | Hoàn tất `T-101` đến `T-111`, `.audit/security-audit-phase1.md` (`PASS`) và `.audit/decisions.tsv` |
| `IC-2` | Cổng tích hợp ngoại tuyến Pha 2 | `P2` | `ROLE-QA` | `PASS` | `tests/wsl/test-phase2-offline.sh` (`67/67` xanh, thoát `0`, `0` byte `\r`, commit `4773abd` & bản khớp G3) |
| `G3` | Cổng đối kháng tốc độ & gọi Tool JSON (`DR-10`) | `P2` | `ROLE-QA` | `PASS` | `.audit/g3-benchmark-report.md` (`qwen3.5-9b-q6_k` `PASS`: `32.85 tok/s` @32k, `25/25` JSON, `0` `<think>`, `active-agent.gguf` & `9500 MiB`) |
| **`M2`** | **Cột mốc 2: Chốt Model Coding chính thức** | **`P2`** | **`ROLE-LEAD`** | **`DONE`** | Hoàn tất `T-201` đến `T-206`, `.audit/g3-benchmark-raw.json`, `active-agent.gguf -> Qwen3.5-9B-Q6_K.gguf` và `.audit/decisions.tsv` |
| `IC-3` | Cổng tích hợp ngoại tuyến Pha 3 | `P3` | `ROLE-QA` | `PASS` | `tests/wsl/test-preflight-offline.sh` (`166/166` xanh) & `tests/windows/test-session-scripts.ps1` (`19/19` xanh), thoát `0`, phủ mã `0, 10, 11, 12, 13, 14` (`4a369d3`, `6ca35e1`) |
| `G4` | Cổng bảo mật Loopback, Auth & Hủy SSE (`DR-11c`) | `P3` | `ROLE-QA` + `ROLE-SEC` | `PASS` | `.audit/verification-g4.log` (`127.0.0.1:9931`, `401`/`200`, CORS `evil.example` chặn, hủy SSE `156 ms`/`146 ms`, user `local-ai`, VRAM delta `-39`/`+29 MiB`, 2 chu kỳ xanh) |
| **`M3`** | **Cột mốc 3: Dịch vụ `systemd` & On-Demand hoàn tất** | **`P3`** | **`ROLE-LEAD`** | **`DONE`** | Hoàn tất `T-301` đến `T-306`, `.audit/verification-g4.log` (ký kép `ROLE-QA` + `ROLE-SEC`) và `.audit/decisions.tsv` |
| `IC-4` | Cổng tích hợp tài liệu & cấu hình Pha 4 | `P4` | `ROLE-QA` | `PASS` | `tests/windows/test-ic4-docs.ps1` (`23/23` xanh, cây 5.5 RFC `20/20`, `ConvertFrom-Json` & `json.tool` thoát `0`, `0` link `brain/`) |
| `G5` | Cổng tích hợp đầu cuối Antigravity IDE `v2.8.0` | `P4` | `ROLE-QA` + `ROLE-SEC` | `PASS` | `.audit/verification-g5.log` (`local-coder-agent`, vá 2 tệp `total=198.0`, hủy UI `26.8 ms`, chỉ `127.0.0.1:9931`, thu hồi `7273 MiB` VRAM) |
| **`M4`** | **Cột mốc 4: Tích hợp Antigravity IDE hoàn tất** | **`P4`** | **`ROLE-LEAD`** | **`DONE`** | Hoàn tất `T-401` đến `T-404`, `.audit/verification-g5.log` (ký kép `ROLE-QA` + `ROLE-SEC`) và `.audit/decisions.tsv` |
| `V-FINAL` | Kiểm toán bảo mật & Hồi quy Cold-Start độc lập | `P5` | `ROLE-SEC` + `ROLE-QA` | `PENDING` | `.audit/security-audit-release.md` & `independent-verification-report.md` |
| **`M5`** | **Cột mốc 5: Sẵn sàng Human Gate 2** | **`P5`** | **`ROLE-LEAD`** | **`PENDING`** | Hoàn tất `T-501` đến `T-503` |

---

## 3. Bảng theo dõi chi tiết 30 Task (`T-101` đến `T-503`)

| Task ID | Pha | Đợt (Wave) | Vai trò chủ trì | Tên ngắn tác vụ | Trạng thái |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `T-101` | `P1` | `Wave 1.0` (Seq) | `ROLE-LEAD` | Khởi tạo cây thư mục, `.gitignore` và `.gitattributes` | `DONE` (`0bd7188`) |
| `T-102` | `P1` | `Wave 1.1` (Par) | `ROLE-RUNTIME` | Tạo và xác thực `manifest/runtime.lock.json` | `DONE` (`c476673`) |
| `T-103` | `P1` | `Wave 1.1` (Par) | `ROLE-MODEL` | Tạo và xác thực `manifest/models.lock.json` | `DONE` (`1b4a2b7`) |
| `T-104` | `P1` | `Wave 1.1` (Par) | `ROLE-INFRA` | Xây dựng `scripts/windows/update-wslconfig.ps1` | `DONE` (`31574b9`) |
| `T-105` | `P1` | `Wave 1.2` (Par) | `ROLE-INFRA` | Xây dựng `scripts/wsl/sanitize-wsl.sh` | `DONE` (`34b0be9`, fix `40ce82c`) |
| `T-106` | `P1` | `Wave 1.2` (Par) | `ROLE-RUNTIME` | Xây dựng `scripts/wsl/install-runtime.sh` | `DONE` (`ce045ab`) |
| `T-107` | `P1` | `Wave 1.3` (Seq) | `ROLE-QA` | Xây dựng và chạy bộ kiểm thử ngoại tuyến Pha 1 (`IC-1`) | `DONE` (`884f54f`, `e7431a1`) |
| `T-108` | `P1` | `Wave 1.4` (Seq) | `ROLE-INFRA` + `SEC` | Thực thi `.wslconfig` và vệ sinh dịch vụ WSL2 (`DR-08`) | `DONE` (`ROLE-SEC PASS`) |
| `T-109` | `P1` | `Wave 1.5` (Seq) | `ROLE-RUNTIME` | Cài đặt `llama.cpp` `b12864` vào `/opt/local-ai` | `DONE` (`--jinja` default on) |
| `T-110` | `P1` | `Wave 1.6` (Seq) | `ROLE-QA` | Thực nghiệm vòng đời WSL2 90 giây và nghiệm thu Cổng `G1` | `DONE` (`VM_PERSISTED`) |
| `T-111` | `P1` | `Wave 1.7` (Seq) | `ROLE-QA` | Thực nghiệm biên `/dev/dxg` WDDM và nghiệm thu Cổng `G2` | `DONE` (`WDDM_SYSMEM_SPILL`, `9664 MiB`) |
| `T-201` | `P2` | `Wave 2.1` (Par) | `ROLE-MODEL` | Xây dựng `scripts/wsl/fetch-model.sh` | `DONE` (`143cbfb`) |
| `T-202` | `P2` | `Wave 2.1` (Par) | `ROLE-RUNTIME` | Xây dựng `profiles/agent.env` và `profiles/fim.env.example` | `DONE` (`21ad2f0`) |
| `T-203` | `P2` | `Wave 2.2` (Seq) | `ROLE-MODEL` | Xây dựng `scripts/wsl/benchmark.sh` | `DONE` (`638118b`) |
| `T-204` | `P2` | `Wave 2.3` (Seq) | `ROLE-QA` | Xây dựng và chạy bộ kiểm thử ngoại tuyến Pha 2 (`IC-2`) | `DONE` (`4773abd`, `67/67` xanh) |
| `T-205` | `P2` | `Wave 2.4` (Seq) | `ROLE-MODEL` | Tải và xác minh `sha256sum` các model ứng viên trên `ext4` | `DONE` (`sha256sum` khớp 100%) |
| `T-206` | `P2` | `Wave 2.5` (Seq) | `ROLE-MODEL` + `QA` | Chạy đối kháng `benchmark.sh`, nghiệm thu `G3` và chốt `DR-10` | `DONE` (`qwen3.5-9b-q6_k`, `9500 MiB`) |
| `T-301` | `P3` | `Wave 3.1` (Par) | `ROLE-RUNTIME` | Xây dựng cổng tiền kiểm `scripts/wsl/preflight.sh` | `DONE` (`75340ab`) |
| `T-302` | `P3` | `Wave 3.1` (Par) | `ROLE-INFRA` | Xây dựng `systemd/local-ai@.service` và `deploy-service.sh` | `DONE` (`2d58b90`) |
| `T-303` | `P3` | `Wave 3.1` (Par) | `ROLE-API` | Xây dựng `start-session.ps1` và `stop-session.ps1` | `DONE` (`a3246be`) |
| `T-304` | `P3` | `Wave 3.1` (Par) | `ROLE-QA` | Xây dựng `smoke-test.ps1` và unit test ngoại tuyến Pha 3 | `DONE` (`c5e9450`, `4a369d3`, `6ca35e1`) |
| `T-305` | `P3` | `Wave 3.2` (Seq) | `ROLE-QA` + `INFRA` | Chạy `IC-3` và triển khai thực tế `deploy-service.sh` | `DONE` (`185/185` xanh, `is-enabled=disabled`) |
| `T-306` | `P3` | `Wave 3.3` (Seq) | `ROLE-QA` + `SEC` | Thực thi vòng đời On-Demand và nghiệm thu Cổng `G4` | `DONE` (`ROLE-QA` + `ROLE-SEC PASS`, `DR-11c` đóng) |
| `T-401` | `P4` | `Wave 4.1` (Par) | `ROLE-AGY` | Xây dựng `openvsx-setup.md` và `keybindings.sample.json` | `DONE` (`d5302b8`, `ee66a72`, `dd6fa8e`) |
| `T-402` | `P4` | `Wave 4.1` (Par) | `ROLE-API` | Xây dựng đặc tả `generic-openai/client-contract.md` | `DONE` (`7576f8b`) |
| `T-403` | `P4` | `Wave 4.1` (Par) | `ROLE-LEAD` | Biên soạn tài liệu vận hành tổng thể `README.md` | `DONE` (`dddd3cd`) |
| `T-404` | `P4` | `Wave 4.2` (Seq) | `ROLE-AGY` + `QA` + `SEC` | Hợp nhất `IC-4`, tích hợp Antigravity IDE và nghiệm thu `G5` | `DONE` (`b689a0c`, `ROLE-QA` + `ROLE-SEC PASS`) |
| `T-501` | `P5` | `Wave 5.1` (Par) | `ROLE-SEC` | Kiểm toán bảo mật độc lập toàn hệ thống trước phát hành | `PLANNED` |
| `T-502` | `P5` | `Wave 5.2` (Seq) | `ROLE-QA` | Kiểm thử hồi quy Cold-Start, tính lũy đẳng và Rollback | `PLANNED` |
| `T-503` | `P5` | `Wave 5.3` (Seq) | `ROLE-LEAD` | Đối chiếu nhật ký quyết định và trình duyệt `Human Gate 2` | `PLANNED` |

---

## 4. Sổ theo dõi Yêu cầu Thay đổi Kiến trúc (Architecture Change Requests)

- Hiện tại: **`0` ACR đang mở** (Toàn bộ `ADR-001` đến `ADR-007` giữ nguyên 100%; tại `T-109` đã xác minh `--jinja` bật mặc định trong `llama.cpp b12864`, tại `T-206` model thắng cuộc `qwen3.5-9b-q6_k` vượt cổng `G3` với đúng danh sách cờ mục 3.4 RFC, và tại `T-305`/`T-306` `local-ai@agent.service` chạy ổn định dưới sandbox 5 lớp nguyên văn mục 3.4 RFC không cần sửa chỉ thị nên không phát sinh `ACR-001`).
