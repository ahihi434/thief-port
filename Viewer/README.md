# SceneViewer cho iPhone

Ứng dụng độc lập xem cảnh tĩnh từ thư mục GameData v1 mà người dùng có quyền sử dụng. Không kèm tài nguyên, trình trích xuất hay màn chơi. Đặc tả byte và hệ trục nằm ở README cấp trên và Contracts.

1. Ký IPA dành cho iOS 16 trở lên với thông tin cấp phép phù hợp. Mở app khi chưa có dữ liệu để kiểm tra màn hình thư viện.
2. Nếu gói là ZIP, giải nén bằng Tệp. Nhấn Nhập thư mục, chọn đúng thư mục chứa manifest.json và đợi kiểm tra. App chép vào vùng tạm, kiểm tra SHA-256 rồi thay Documents/GameData. Gói cũ được giữ nếu bước kiểm tra thất bại. Hash tự khai chỉ phát hiện hỏng dữ liệu. Chỉ dùng gói đáng tin cậy.
3. Chọn một cảnh. Kéo bên trái để đi theo hướng nhìn hoặc sang ngang, kéo bên phải để xoay. Quay lại thư viện để đóng cảnh. Mở lại app để kiểm tra nạp dữ liệu đã lưu.
4. Thử nhập thư mục thiếu manifest hoặc có hash sai. Xác nhận app báo lỗi và gói trước vẫn mở được.

## Phạm vi

- Cần một node đang hoạt động gắn component camera đang bật, hoặc một spawn nếu không có camera. Từ chối nhiều lựa chọn cùng loại. Dùng vị trí và hướng nhìn của node, giữ đường chân trời ngang. Tốc độ của camera quan sát là 3 đơn vị mỗi giây. Camera tự do không xử lý va chạm, logic hay âm thanh.
- Vẽ mesh tĩnh GDM1 theo transform phân cấp, kiểm tra khoảng chỉ số, slot vật liệu khi nạp, màu tuyến tính và diffuse 2D được MetalKit hỗ trợ. Dùng ánh sáng môi trường và một nguồn sáng định hướng của trình xem. Vẽ hai mặt, ghi depth, không pha trong suốt. Chỉ nạp tài nguyên GPU của cảnh được chọn, dùng lại theo đường dẫn hash.
- Giới hạn gói 4 GiB, tối đa 50.000 mục kể cả thư mục, 256 MiB mỗi tệp, manifest 8 MiB, JSON cảnh 32 MiB. Không giải nén trong app. Bộ đọc chỉ kiểm tra phần hợp đồng dùng để xem, không kiểm định toàn bộ JSON Schema, nội dung component hoặc hình collider. Lỗi giải mã texture và lỗi GPU được báo khi mở cảnh.
- Workflow kiểm tra trình đọc, phép chiếu và culling trên macOS rồi build Release arm64. Chỉ cho phép executable, thư viện Metal, Info.plist và PkgInfo vào app. Cần kiểm tra hiệu năng trên iPhone thật.
