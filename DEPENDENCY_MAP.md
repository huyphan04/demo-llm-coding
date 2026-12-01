# Bản đồ phụ thuộc và chiến lược thực thi (Dependency Map): Local AI System

**Mục tiêu.** Xác lập đồ thị phụ thuộc không chu trình (DAG) giữa toàn bộ 30 Task (`T-101` đến `T-503`), chỉ rõ đường găng (Critical Path), các đợt thực thi song song (Parallel Waves), các điểm khóa tuần tự trên phần cứng dùng chung, cùng các điểm kiểm tra tích hợp (`IC-1` đến `IC-4`) và nghiệm thu (`G1` đến `G5`, `V-FINAL`).

---

## 1. Sơ đồ phụ thuộc tổng thể (Mermaid DAG)

```mermaid
flowchart TD
    subgraph P1["Pha P1: Khung dự án, Vệ sinh WSL2, Runtime & Cổng G1, G2 (M1)"]
        T101["T-101: Scaffold, .gitignore, .gitattributes<br/>(ROLE-LEAD, Seq W1.0)"]
        T102["T-102: manifest/runtime.lock.json<br/>(ROLE-RUNTIME, Par W1.1)"]
        T103["T-103: manifest/models.lock.json<br/>(ROLE-MODEL, Par W1.1)"]
        T104["T-104: update-wslconfig.ps1<br/>(ROLE-INFRA, Par W1.1)"]
        T105["T-105: sanitize-wsl.sh<br/>(ROLE-INFRA, Par W1.2)"]
        T106["T-106: install-runtime.sh<br/>(ROLE-RUNTIME, Par W1.2)"]
        T107["T-107: Offline Unit Tests Pha 1 [IC-1]<br/>(ROLE-QA, Seq W1.3)"]
        T108["T-108: Thực thi .wslconfig & sanitize WSL2<br/>(ROLE-INFRA + ROLE-SEC, Seq W1.4)"]
        T109["T-109: Cài đặt llama.cpp b12864 trên ext4<br/>(ROLE-RUNTIME, Seq W1.5)"]
        T110["T-110: Kiểm chứng vòng đời WSL2 90s [Gate G1]<br/>(ROLE-QA, Seq W1.6)"]
        T111["T-111: Kiểm chứng biên /dev/dxg VRAM [Gate G2]<br/>(ROLE-QA, Seq W1.7)"]
    end

    subgraph P2["Pha P2: Trọng số GGUF, Benchmark Model & Cổng G3 (M2)"]
        T201["T-201: fetch-model.sh<br/>(ROLE-MODEL, Par W2.1)"]
        T202["T-202: profiles/agent.env & fim.env.example<br/>(ROLE-RUNTIME, Par W2.1)"]
        T203["T-203: benchmark.sh (llama-bench + 5 Tool JSON)<br/>(ROLE-MODEL, Seq W2.2)"]
        T204["T-204: Offline Unit Tests Pha 2 [IC-2]<br/>(ROLE-QA, Seq W2.3)"]
        T205["T-205: Tải & xác minh SHA256 GGUF ứng viên<br/>(ROLE-MODEL, Seq W2.4)"]
        T206["T-206: Chạy đối kháng & chốt DR-10 [Gate G3]<br/>(ROLE-MODEL + QA + RUNTIME, Seq W2.5)"]
    end

    subgraph P3["Pha P3: Dịch vụ systemd, On-Demand & Cổng G4 (M3)"]
        T301["T-301: preflight.sh<br/>(ROLE-RUNTIME, Par W3.1)"]
        T302["T-302: local-ai@.service & deploy-service.sh<br/>(ROLE-INFRA, Par W3.1)"]
        T303["T-303: start-session.ps1 & stop-session.ps1<br/>(ROLE-API, Par W3.1)"]
        T304["T-304: smoke-test.ps1 & Offline Tests Pha 3<br/>(ROLE-QA, Par W3.1)"]
        T305["T-305: Chạy [IC-3] & deploy-service.sh thật<br/>(ROLE-QA + ROLE-INFRA, Seq W3.2)"]
        T306["T-306: Thực thi On-Demand & hủy SSE [Gate G4]<br/>(ROLE-QA + ROLE-SEC, Seq W3.3)"]
    end

    subgraph P4["Pha P4: Tích hợp Antigravity IDE & Cổng G5 (M4)"]
        T401["T-401: openvsx-setup.md & keybindings.sample.json<br/>(ROLE-AGY, Par W4.1)"]
        T402["T-402: generic-openai/client-contract.md<br/>(ROLE-API, Par W4.1)"]
        T403["T-403: README.md vận hành tổng thể<br/>(ROLE-LEAD, Par W4.1)"]
        T404["T-404: Hợp nhất [IC-4] & E2E IDE Test [Gate G5]<br/>(ROLE-AGY + QA + SEC, Seq W4.2)"]
    end

    subgraph P5["Pha P5: Kiểm chứng độc lập & Human Gate 2 (M5)"]
        T501["T-501: Kiểm toán bảo mật phát hành độc lập<br/>(ROLE-SEC, Par W5.1)"]
        T502["T-502: Kiểm thử Cold-Start, Idempotency & Rollback<br/>(ROLE-QA, Seq W5.2)"]
        T503["T-503: Đối chiếu quyết định & trình Human Gate 2<br/>(ROLE-LEAD, Seq W5.3)"]
    end

    T101 --> T102
    T101 --> T103
    T101 --> T104
    T104 --> T105
    T102 --> T106
    T102 --> T107
    T103 --> T107
    T104 --> T107
    T105 --> T107
    T106 --> T107
    T107 --> T108
    T108 --> T109
    T109 --> T110
    T110 --> T111

    T103 --> T201
    T111 --> T201
    T111 --> T202
    T201 --> T203
    T202 --> T203
    T201 --> T204
    T202 --> T204
    T203 --> T204
    T204 --> T205
    T205 --> T206

    T206 --> T301
    T206 --> T302
    T110 --> T303
    T206 --> T303
    T206 --> T304
    T301 --> T305
    T302 --> T305
    T303 --> T305
    T304 --> T305
    T305 --> T306

    T306 --> T401
    T306 --> T402
    T306 --> T403
    T401 --> T404
    T402 --> T404
    T403 --> T404

    T404 --> T501
    T404 --> T502
    T501 --> T502
    T501 --> T503
    T502 --> T503
```

---

## 2. Bảng tra cứu phụ thuộc từng Task (Adjacency Table)

| Task ID | Phụ thuộc trực tiếp (Predecessors) | Mở khóa trực tiếp (Successors) | Chế độ chạy | Đợt thực thi (Wave) | Thuộc Đường găng |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `T-101` | Không có (Gốc dự án) | `T-102`, `T-103`, `T-104` | Tuần tự | `Wave 1.0` | **Có** |
| `T-102` | `T-101` | `T-106`, `T-107` | Song song (Worktree) | `Wave 1.1` | Không (dư biên nhẹ) |
| `T-103` | `T-101` | `T-107`, `T-201` | Song song (Worktree) | `Wave 1.1` | Không |
| `T-104` | `T-101` | `T-105`, `T-107` | Song song (Worktree) | `Wave 1.1` | **Có** |
| `T-105` | `T-101`, `T-104` | `T-107` | Song song (Worktree) | `Wave 1.2` | **Có** |
| `T-106` | `T-102` | `T-107` | Song song (Worktree) | `Wave 1.2` | **Có** (đồng găng với `T-105`) |
| `T-107` | `T-102`, `T-103`, `T-104`, `T-105`, `T-106` | `T-108` | Tuần tự (`IC-1`) | `Wave 1.3` | **Có** |
| `T-108` | `T-107` | `T-109` | Tuần tự (Host/WSL2) | `Wave 1.4` | **Có** |
| `T-109` | `T-108` | `T-110` | Tuần tự (WSL2 `ext4`) | `Wave 1.5` | **Có** |
| `T-110` | `T-109` | `T-111`, `T-303` | Tuần tự (`Gate G1`) | `Wave 1.6` | **Có** |
| `T-111` | `T-110` | `T-201`, `T-202` | Tuần tự (`Gate G2`) | `Wave 1.7` | **Có** |
| `T-201` | `T-103`, `T-111` | `T-203`, `T-204` | Song song (Worktree) | `Wave 2.1` | **Có** |
| `T-202` | `T-111` | `T-203`, `T-204` | Song song (Worktree) | `Wave 2.1` | Không |
| `T-203` | `T-201`, `T-202` | `T-204` | Tuần tự (Viết mã) | `Wave 2.2` | **Có** |
| `T-204` | `T-201`, `T-202`, `T-203` | `T-205` | Tuần tự (`IC-2`) | `Wave 2.3` | **Có** |
| `T-205` | `T-204` | `T-206` | Tuần tự (Mạng/`ext4`) | `Wave 2.4` | **Có** |
| `T-206` | `T-205` | `T-301`, `T-302`, `T-303`, `T-304` | Tuần tự (`Gate G3`) | `Wave 2.5` | **Có** |
| `T-301` | `T-206` | `T-305` | Song song (Worktree) | `Wave 3.1` | **Có** (đồng găng với `T-302`, `T-304`) |
| `T-302` | `T-206` | `T-305` | Song song (Worktree) | `Wave 3.1` | **Có** |
| `T-303` | `T-110`, `T-206` | `T-305` | Song song (Worktree) | `Wave 3.1` | Không |
| `T-304` | `T-206` | `T-305` | Song song (Worktree) | `Wave 3.1` | **Có** |
| `T-305` | `T-301`, `T-302`, `T-303`, `T-304` | `T-306` | Tuần tự (`IC-3` + Deploy) | `Wave 3.2` | **Có** |
| `T-306` | `T-305` | `T-401`, `T-402`, `T-403` | Tuần tự (`Gate G4`) | `Wave 3.3` | **Có** |
| `T-401` | `T-306` | `T-404` | Song song (Worktree) | `Wave 4.1` | **Có** |
| `T-402` | `T-306` | `T-404` | Song song (Worktree) | `Wave 4.1` | Không |
| `T-403` | `T-306` | `T-404` | Song song (Worktree) | `Wave 4.1` | Không |
| `T-404` | `T-401`, `T-402`, `T-403` | `T-501`, `T-502` | Tuần tự (`IC-4` + `Gate G5`) | `Wave 4.2` | **Có** |
| `T-501` | `T-404` | `T-502`, `T-503` | Song song (Chỉ đọc) | `Wave 5.1` | **Có** |
| `T-502` | `T-404`, `T-501` | `T-503` | Tuần tự (Cold-Start GPU) | `Wave 5.2` | **Có** |
| `T-503` | `T-501`, `T-502` | `10. Release Approval` | Tuần tự (`V-FINAL`) | `Wave 5.3` | **Có** |

---

## 3. Phân tích Đường găng (Critical Path)

Chuỗi phụ thuộc dài nhất quyết định tổng thời gian hoàn thành toàn dự án gồm **22 nút nối tiếp**:

`T-101` -> `T-104` -> `T-105` (đồng thời `T-102 -> T-106`) -> `T-107` (`IC-1`) -> `T-108` -> `T-109` -> `T-110` (`G1`) -> `T-111` (`G2`) -> `T-201` -> `T-203` -> `T-204` (`IC-2`) -> `T-205` -> `T-206` (`G3`) -> `T-302` (đồng thời `T-301`, `T-304`) -> `T-305` (`IC-3`) -> `T-306` (`G4`) -> `T-401` -> `T-404` (`IC-4`, `G5`) -> `T-501` -> `T-502` -> `T-503` (`V-FINAL`).

**Ba nút thắt vật lý chiếm thời lượng lớn nhất trên đường găng:**
1. **`T-205` (Tải ~15.5 GB đến 23.8 GB tệp GGUF từ HuggingFace):** Phụ thuộc trực tiếp vào băng thông đường truyền Internet thực tế và tốc độ ghi tuần tự vào `ext4.vhdx` trên NVMe `C:`.
2. **`T-206` (Đo kiểm 5 lượt lặp `llama-bench` tại 4 mốc ngữ cảnh tới 32k cộng 5 bài test gọi tool JSON trên cả hai ứng viên):** Bắt buộc độc chiếm GPU RTX 3060, không thể chạy song song hai model cùng lúc vì làm sai lệch bộ nhớ và băng thông GDDR6.
3. **`T-108` đến `T-111` (Khởi động lại WSL2 theo quy tắc 8 giây, chờ 90 giây đóng terminal tại `G1` và kiểm chứng OOM `/dev/dxg` tại `G2`):** Bắt buộc tuần tự để kết quả thực nghiệm không nhiễu chéo.

---

## 4. Kế hoạch thực thi song song theo Đợt (Parallel Execution Plan)

| Đợt song song | Các Task chạy đồng thời | Phân bổ Agent & Worktree | Lý do an toàn để chạy song song |
| :--- | :--- | :--- | :--- |
| **`Wave 1.1`** | `T-102`, `T-103`, `T-104` | `ROLE-RUNTIME` (`wt-t102`), `ROLE-MODEL` (`wt-t103`), `ROLE-INFRA` (`wt-t104`) | Ba tệp hoàn toàn tách rời (`manifest/runtime.lock.json`, `manifest/models.lock.json`, `scripts/windows/update-wslconfig.ps1`), chỉ ghi tệp trong worktree, không chạm WSL2. |
| **`Wave 1.2`** | `T-105`, `T-106` | `ROLE-INFRA` (`wt-t105`), `ROLE-RUNTIME` (`wt-t106`) | Tách biệt hoàn toàn giữa `scripts/wsl/sanitize-wsl.sh` và `scripts/wsl/install-runtime.sh`, không chạy lệnh cài đặt lên hệ thống thật. |
| **`Wave 2.1`** | `T-201`, `T-202` | `ROLE-MODEL` (`wt-t201`), `ROLE-RUNTIME` (`wt-t202`) | `scripts/wsl/fetch-model.sh` và `profiles/*.env` không dùng chung tệp ghi; cả hai đều đọc ngưỡng VRAM đã chốt từ `G2`. |
| **`Wave 3.1`** | `T-301`, `T-302`, `T-303`, `T-304` | `ROLE-RUNTIME` (`wt-t301`), `ROLE-INFRA` (`wt-t302`), `ROLE-API` (`wt-t303`), `ROLE-QA` (`wt-t304`) | Đợt song song rộng nhất dự án (4 Agent cùng lúc). Bốn tập tệp hoàn toàn độc lập, giao tiếp với nhau thuần túy qua chữ ký CLI và bảng mã thoát mục 3.2, 3.3 của RFC. |
| **`Wave 4.1`** | `T-401`, `T-402`, `T-403` | `ROLE-AGY` (`wt-t401`), `ROLE-API` (`wt-t402`), `ROLE-LEAD` (`main` hoặc `wt-t403`) | Ba cụm tài liệu và cấu hình mẫu nằm ở ba thư mục khác nhau (`clients/antigravity/`, `clients/generic-openai/`, `README.md` gốc). |

**Lý do cấm chạy song song ở các đợt còn lại:** Mọi đợt thực thi hệ thống (`Wave 1.4` đến `1.7`, `Wave 2.4` đến `2.5`, `Wave 3.2` đến `3.3`, `Wave 4.2`, `Wave 5.2`) đều chia sẻ chung một Utility VM WSL2 Ubuntu và một GPU RTX 3060 12GB duy nhất. Chạy chồng chéo hai tác vụ hệ thống sẽ làm sai lệch số đo VRAM trống hoặc làm gãy kết nối `wsl.exe` khi `wsl --shutdown` diễn ra.

---

## 5. Điểm kiểm tra tích hợp (`IC`) và Điểm nghiệm thu (`G`)

| Mã điểm kiểm tra | Loại | Vị trí chặn | Điều kiện vượt qua bắt buộc |
| :--- | :--- | :--- | :--- |
| `IC-1` | Integration Checkpoint | Sau `T-106`, trước `T-108` | Hợp nhất `Wave 1.1` và `1.2` không xung đột Git; `test-phase1-offline.sh` đạt 100%; không có ký tự `\r` trong `*.sh` và `*.json`. |
| `G1` | Verification Gate | Tại `T-110` | Hoàn tất phép đo 90 giây đóng toàn bộ `wsl.exe`; chốt cấu hình `KeepAliveMode` bằng số liệu thực đo (`DR-11a`). |
| `G2` | Verification Gate | Tại `T-111` | Hoàn tất phép đo biên cấp phát `/dev/dxg` trên driver `621.40`; chốt công thức tính `LOCAL_AI_MIN_FREE_VRAM_MIB` (`DR-11b`). |
| `IC-2` | Integration Checkpoint | Sau `T-203`, trước `T-205` | Hợp nhất `Wave 2.1` và `2.2` sạch; `test-phase2-offline.sh` chứng minh `fetch-model.sh` chặn đúng giấy phép cấm và xóa `.part` khi sai mã băm. |
| `G3` | Verification Gate | Tại `T-206` | Chốt model chiến thắng (`DR-10`) đạt `tg128 >= 25 tok/s` tại 32k, `0` lỗi cú pháp JSON trên 5 bài gọi tool đa tệp và không tràn Shared GPU Memory. |
| `IC-3` | Integration Checkpoint | Sau `Wave 3.1`, tại đầu `T-305` | Hợp nhất 4 worktree của `Wave 3.1` sạch; `test-preflight-offline.sh` và `test-session-scripts.ps1` xanh 100% trên mọi mã thoát `0`, `10` đến `14`. |
| `G4` | Verification Gate | Tại `T-306` | `smoke-test.ps1` đạt 4/4 bài kiểm tra trực tiếp trên `local-ai@agent.service`, thời gian dừng sinh mã khi hủy SSE `< 500 ms` (`DR-11c`) và thu hồi 100% VRAM khi `stop-session.ps1`. |
| `IC-4` | Integration Checkpoint | Sau `Wave 4.1`, tại đầu `T-404` | Hợp nhất 3 nhánh tài liệu Pha 4 sạch; `keybindings.sample.json` hợp lệ JSON; mọi đường dẫn và cờ CLI trong `README.md` khớp thực tế mã nguồn. |
| `G5` | Verification Gate | Tại `T-404` | Antigravity IDE `v2.8.0` chạy thành công kịch bản sửa code đa tệp qua `local-coder-agent` với 100% kết nối mạng nằm trong `127.0.0.1:9931`. |
| `V-FINAL` | Independent Release Gate | Tại `T-501` đến `T-503` | Báo cáo kiểm toán bảo mật phát hành (`ROLE-SEC`), kiểm thử Cold-Start/Rollback (`ROLE-QA`) và rà soát chéo nhật ký quyết định không còn cờ đỏ trước `Human Gate 2`. |
