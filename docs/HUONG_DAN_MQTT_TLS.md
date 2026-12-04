# MQTT TLS, WSS và HTTPS — Nhóm 26

## Kiến trúc và phạm vi

Bản cập nhật dựa trên nhom26-smart-home-main.zip (23/10/2026) và bản vá MQTT TLS ngày 28/11. Giữ nguyên flow, controller, môi trường, dashboard template, GPIO, database và topic. Chuyển web cổng 1880 sang HTTPS (Socket.IO dùng HTTPS/WSS), cổng 1884 sang MQTT WSS, cổng 8883 là MQTT TLS trực tiếp cho ESP32. Cổng MQTT TCP 1883 dành cho controller và integration cục bộ. Broker từ chối device không dùng MQTT TLS trực tiếp và operator dùng TCP không TLS. Voice không có fallback ws://. Không thay đổi ACL topic. Không mở LAN/Internet. Không phải mã hóa đầu-cuối giữa các client, không phải mTLS. Serial RFC2217 cổng 4000 là kênh cấp tài khoản cục bộ chưa mã hóa; SQLite và file cấu hình không được TLS mã hóa khi lưu. Token MQTT operator hiện là tài khoản theo máy, không tự hết hiệu lực theo phiên web; nâng cấp này không thay đổi cơ chế đó. Không dùng setInsecure, SkipCertificateCheck, hoặc bỏ kiểm tra chứng chỉ.

## Cài trên từng máy Windows

Dừng Wokwi và chạy `tat_node_red.bat` trước khi cập nhật. Sao lưu riêng tư dữ liệu và firmware cũ. Giữ nguyên `node_red/data/security.json`, database và CA/key hiện có; không xóa để sửa lỗi. Cần Node.js >=22.13, Git for Windows (OpenSSL) hoặc OpenSSL riêng, VS Code/Wokwi với Private Gateway, Arduino CLI + ESP32 core và các thư viện trong `wokwi/libraries.txt`. Chạy `cai_dat_node_red.bat` nếu chưa cài dependencies. Lệnh dưới đây thực hiện tại thư mục repo đã clone (ví dụ `D:\IOT`).

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\node_red\setup-mqtt-tls.ps1
```

Nếu OpenSSL không nằm trong PATH, script tìm Git for Windows hoặc dùng `-OpenSsl 'C:\Program Files\Git\usr\bin\openssl.exe'` với đường dẫn thực tế. Script tạo hoặc tái sử dụng CA và chứng chỉ broker, kiểm tra SAN host.wokwi.internal, localhost, 127.0.0.1, xuất CA DER `node_red/data/tls/ca-cert.cer` và header công khai `wokwi/mqtt_root_ca.h`. Không tự sinh CA mới khi bộ khóa hiện có không đầy đủ. Dùng thư mục TLS mặc định cho hướng dẫn này.

Kiểm tra file CA do chính script trên máy mình tạo, xác nhận đúng nguồn, rồi chỉ import **CA công khai** vào kho CurrentUser Root:

```powershell
$ca = (Resolve-Path .\node_red\data\tls\ca-cert.cer).Path
certutil -dump $ca
Import-Certificate -FilePath $ca -CertStoreLocation Cert:\CurrentUser\Root
```

Nếu Windows hiện hộp xác nhận, kiểm tra đúng CA `Nhom26 Lab Root CA` do mình vừa tạo. Import root CA làm máy tin cậy chứng chỉ do CA này ký, không chỉ một trang localhost. Giữ tuyệt đối bí mật `ca-key.pem` và `broker-key.pem`; không import private key, không chia sẻ bộ CA/key của người khác, không bỏ qua cảnh báo chứng chỉ. Khi không còn dùng lab, có thể gỡ **đúng thumbprint CA của lab** khỏi `Cert:\CurrentUser\Root` (xem thumbprint từ `Get-PfxCertificate -FilePath $ca` trước khi gỡ); không xóa các CA khác. Đóng/mở lại Chrome hoặc Edge nếu cần.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\wokwi\build.ps1
```

Build riêng trên mỗi máy do firmware chứa CA công khai tương ứng với server đó. Nếu Arduino CLI không có tại đường dẫn mặc định D:\Tools\arduino\arduino-cli.exe, thêm `-ArduinoCli '<duong-dan-thuc-te>' -ArduinoConfig '<duong-dan-config>'` hoặc cài và đặt trong PATH. Build OK phải có `wokwi/build/tls/sketch.ino.merged.bin` và `.elf`. Wokwi trỏ tới đường dẫn mới, không nạp firmware cũ ở build/.

```powershell
.\khoi_dong_node_red.bat
```

Mở `https://localhost:1880/dashboard/room`, `https://localhost:1880/voice/voice.html`, editor `https://localhost:1880/`. Dùng tài khoản hiện có từ `node_red/data/TAI_KHOAN_DEMO.txt` (nếu file cũ ghi HTTP thì dùng HTTPS như trên). Khởi động Wokwi sau khi Build OK; Serial Monitor cần hiện WiFi OK và `MQTT TLS connecting to host.wokwi.internal:8883 ... OK`. Không copy mật khẩu hay token vào chat/log ảnh demo.

## Kiểm thử

`cd node_red; npm test; cd ..`. Chạy `python -m pip install paho-mqtt playwright` nếu cần; có Chrome được cấu hình tin cậy CA. Chạy `python .\test\test_node_red_e2e.py` và `python .\test\test_node_red_e2e.py --browser` trên máy Windows sau setup. E2E dùng topic test riêng, database và cổng thử riêng (HTTPS 1881, TCP 1885, WSS 1886, MQTT TLS 1887); không chạy đồng thời hai E2E. Các test xác thực chứng chỉ bằng CA, không bỏ qua lỗi chứng chỉ. Unit tests không thay thế kiểm thử Aedes/Wokwi thật.

- ESP32 gửi cảm biến, nhận lệnh và gửi state qua TLS 8883. Tắt/mở lại Wokwi kiểm tra reconnect.
- Dashboard và Editor mở HTTPS không cảnh báo; Network -> WS trong DevTools hiển thị `wss://...` cho Socket.IO (có thể bắt đầu bằng polling qua HTTPS). Dashboard bật/tắt relay, AUTO/MANUAL/SLEEP, lịch sử vẫn đúng.
- Voice mở HTTPS, MQTT over WSS `wss://localhost:1884/mqtt`; kiểm tra nút và micro thực tế. Web login cookie có Secure, HttpOnly và SameSite=Strict.
- Kiểm thử âm: device/voice plaintext TCP bị từ chối, WS plaintext không upgrade trên 1884, CA sai bị từ chối, ACL không đổi. Chụp PCAP nếu cần chứng minh TLS Application Data ở 8883 và 1884/1880 (không phát tán khóa giải mã).
- Nếu lỗi: xem `node_red/data/node-red-error.log`, đồng hồ Windows, SAN, CA trust, firmware mới và private gateway. Không sửa bằng cách đổi về HTTP hoặc tắt xác minh chứng chỉ.

## Làm việc theo nhóm

Tạo nhánh riêng, chỉ commit mã nguồn/script/docs/tests. Dùng `git status`, `git diff --cached --stat`, `git diff --cached --name-only` trước khi push. Không commit `node_red/data/`, PEM/key, header `mqtt_root_ca.h`, firmware `wokwi/build/`, log, SQLite, mật khẩu và token. Vì `.gitignore` không tự bỏ theo dõi file đã commit từ trước, bỏ theo dõi đúng ba artifact firmware cũ bằng:

```powershell
git rm --cached --ignore-unmatch -- wokwi/build/sketch.ino.merged.bin wokwi/build/sketch.ino.elf wokwi/build/build-info.json
```

Lệnh này chỉ bỏ theo dõi trong index, không xóa file local. Không bắt buộc xóa file firmware cũ khỏi máy; Wokwi dùng thư mục build/tls mới. Mỗi thành viên pull bản đã merge, chạy setup/trust CA và build tại máy của họ. Không chia sẻ private CA/key cho cả nhóm. Cần quyền push hoặc fork và PR. Lần sau đổi CA thì cập nhật trust và build lại firmware. Chứng chỉ server mặc định 365 ngày, CA 1825 ngày; gia hạn trước khi hết hạn, không tự tái sinh CA nếu chưa có kế hoạch thay trust anchor. Triển khai trên LAN/Internet cần thiết kế riêng listener, firewall, DNS/SAN, provisioning và quản lý khóa.

## Trạng thái nghiệm thu

Kết quả 68/68 và 61/61 trong báo cáo 23/10 là của bản cũ, không phải kết quả nghiệm thu TLS/WSS. Bản nâng cấp mới cần kiểm thử lại trên máy nhóm. Mã nguồn đã được kiểm tra unit/syntax trong môi trường soạn bản vá; xem ghi chú kiểm thử đi kèm gói patch. Chưa thực hiện build Arduino và chạy tích hợp Windows/Chrome/Wokwi ở môi trường này.
