# GameData v1 · Phase 0

ContractProbe kiểm tra một hàng đợi Metal và ba tài liệu mô tả định dạng trên iPhone. Ứng dụng chỉ đọc tài liệu đi kèm. Không có game, dữ liệu PC, trình nhập, renderer hoặc logic chơi trong target này.

## Cổng biên dịch

- Chạy `python -m pip install -r Tests/requirements.txt` trong môi trường Python 3.12 riêng rồi chạy `python -m pytest -q Tests`.
- GitHub Actions kiểm tra hợp đồng, dùng XcodeGen tạo dự án, build Release cho iPhone arm64, so khớp ba tệp JSON trong bundle rồi tải lên artifact `ContractProbe-unsigned`.
- Chỉ công nhận kết quả của run thành công trên đúng commit. Giải nén artifact, kiểm tra `Payload/ContractProbe.app` trong IPA, đối chiếu SHA-256 với log CI.
- IPA chưa ký cần được ký và cấp provisioning phù hợp trước khi cài lên iPhone. Bản kiểm tra phải hiện tên GPU, số trường bắt buộc của hai schema và kích thước GDM1. Kết quả này không đo tốc độ dựng hình.

## Hợp đồng lưu trữ

Hai tệp `*.schema.json` dùng [JSON Schema 2020-12](https://json-schema.org/draft/2020-12). Kiểu, khóa bắt buộc, giá trị null và enum nằm trong schema. Các điều kiện liên tệp và thứ tự byte bên dưới cũng bắt buộc. Các bài test hiện kiểm tra định nghĩa, chưa kiểm định một gói dữ liệu thực.

```text
Documents/GameData/
  manifest.json
  heists/<index>/scene.json
  objects/<sha256>.mesh
  objects/<sha256>.png | .ktx
  objects/<sha256>.wav | .m4a
```

JSON UTF-8 không BOM, không khóa trùng, không NaN hay vô cực. Tên tệp phân biệt hoa thường. Từ chối phiên bản khác 1. Mọi thay đổi phá tương thích cần phiên bản mới và kiểm tra lại cả hai phía. `contracts.sha256` cố định byte LF của cả ba định nghĩa.

**Manifest.** `sourceVersion` là phiên bản công cụ nguồn đọc từ metadata. `inputs` liệt kê từng tệp được dùng của bản xuất, kể cả metadata và assembly dùng để đối chiếu. Đường dẫn tương đối từ thư mục nguồn, Unicode NFC, dấu /, cấm đoạn rỗng, dấu chấm đơn hoặc đôi, ký tự điều khiển, dấu hai chấm và dấu gạch ngược. Sắp tăng theo byte UTF-8, không trùng. `sourceBuildSha256` là SHA-256 của chuỗi bản ghi ghép liên tiếp, mỗi bản ghi gồm độ dài đường dẫn u32 LE theo byte, byte đường dẫn và 32 byte SHA-256 thô của tệp. Phạm vi hash là tập đầu vào đã dùng, không phải toàn bộ ổ đĩa. Mọi SHA-256 trong JSON gồm 64 chữ số hex thường.

`files` liệt kê đúng một lần mọi tệp ngoài manifest, gồm kích thước và hash của byte đã giải nén. Mỗi heist có chỉ số nguồn duy nhất, tên hiển thị, đường dẫn cảnh gốc, đường dẫn scene khớp chỉ số và danh sách phụ thuộc bắc cầu chính xác chỉ gồm objects. Tên object phải khớp hash nội dung. Chỉ nhận tệp thuộc ít nhất một cảnh. Hash tự khai phát hiện hỏng dữ liệu, không xác thực người phát hành.

**Nhập và bộ nhớ.** Chỉ nhận một gốc GameData. Kiểm tra đường dẫn, số lượng và tổng byte so với dung lượng khả dụng trước và trong khi đọc. Từ chối liên kết, thoát thư mục, tên trùng sau chuẩn hóa hoặc đổi hoa thường, tệp thừa, kích thước sai và hash sai. Xác minh trong vùng tạm cùng volume trước khi đổi thư mục. Lỗi giữ nguyên bản cũ và nêu đường dẫn, ID cùng lý do. Khi chưa có dữ liệu hợp lệ, launcher tương lai chỉ hiện bộ nhập. Mở từng cảnh theo manifest, giữ tham chiếu tài nguyên theo hash. Khi thoát, dừng audio, hủy tác vụ chờ, đợi GPU hoàn tất rồi giải phóng mọi tài nguyên hết tham chiếu.

## Cảnh

- `sourceBuildSha256`, `index`, `sourceScene` phải trùng manifest. `sources` là tập con của inputs, sắp cùng quy tắc. ID là chuỗi `sourceIndex:pathID` dùng chỉ số từ 0 trong sources và số nguyên có dấu 64 bit khác 0. Kiểm tra miền số khi đọc. Cấm chuyển ID qua số dấu phẩy động. Đối tượng định danh duy nhất, mọi tham chiếu phải phân giải đúng loại.
- Node giữ tên, trạng thái cục bộ, layer, parent (null cho gốc), thứ tự cùng cha từ 0 và TRS cục bộ. Cấm chu trình hay trùng thứ tự. Hệ trục trái +X phải, +Y lên, +Z tới trước. Giữ đơn vị nguồn. Vector cột, world = parent × T × R × S. Quaternion XYZW chuẩn hóa. Giữ dấu scale, xử lý phép phản chiếu đúng một lần khi chọn thứ tự mặt. Normal dùng nghịch đảo chuyển vị. UV0 gốc dưới trái, không lật hai lần. Tọa độ chiều sâu sau chiếu Metal thuộc [0,1].
- Mỗi renderer tham chiếu node, mesh và dãy vật liệu theo slot cục bộ. Diffuse null chỉ khi nguồn không có bản đồ màu. RGBA tuyến tính, UV biến đổi bằng tích từng phần rồi cộng offset. Ảnh PNG hoặc KTX 1, màu diffuse sRGB, alpha thẳng. WAV PCM hoặc M4A AAC, giữ số kênh và tần số lấy mẫu. Không suy diễn dữ liệu còn thiếu.
- Collider dùng không gian cục bộ của node. Size là toàn kích thước, height gồm hai đầu capsule. Chiều dài cạnh và bán kính dương, height ít nhất bằng đường kính. Giữ trigger, enabled và convex. Nếu gặp kiểu hình hoặc topology không biểu diễn được thì dừng, ghi ID và yêu cầu phiên bản mới.
- `components` liên kết vai trò với nguồn đã kiểm chứng. Các vai trò chỉ mô tả phân loại, không khẳng định cảnh có cơ chế cụ thể. `typeName` là định danh đầy đủ, `assemblySha256` nhận diện mã nguồn biên dịch, `auditSha256` là hash của biên bản đối chiếu được lưu riêng. `fields` giữ thứ tự, tên, kiểu và giá trị. Dùng object integer với chuỗi thập phân cho số nguyên, number cho số thực hữu hạn, reference cho liên kết, array cho chuỗi giá trị có thứ tự và record cho cấu trúc lồng nhau. Giữ nguyên tham chiếu và thứ tự điểm tuần tra, tập lựa chọn, âm thanh, trạng thái và thời gian nguồn. Cấm thực thi nội dung dưới dạng mã. Thiếu đối chiếu, tham chiếu đứt, hoặc vai trò chưa hỗ trợ đều chặn xuất.

## Mesh GDM1

Little-endian, không đệm. `Contracts/mesh.layout.json` mô tả từng offset. Ký hiệu dùng định dạng struct. Header `<4sHH8I6f` đúng 64 byte.

| Offset | Kiểu | Trường |
|---:|---|---|
| 0 | 4 byte | ASCII GDM1 |
| 4, 6 | 2 × u16 | version = 1, flags = 0 |
| 8, 12, 16 | 3 × u32 | V đỉnh, I chỉ số, S dải con |
| 20 | u32 | stride = 32 |
| 24 | u32 | vertexOffset = 64 |
| 28 | u32 | indexOffset = 64 + 32V |
| 32 | u32 | rangeOffset = indexOffset + 4I |
| 36 | u32 | fileBytes = rangeOffset + 12S |
| 40, 52 | 2 × float32[3] | AABB cục bộ min XYZ và max XYZ |

Mỗi đỉnh `<8f` gồm position XYZ tại 0, normal XYZ tại 12, UV0 tại 24. Mỗi index là u32 tuyệt đối, nhỏ hơn V. Tam giác theo thứ tự nguồn, các đỉnh chia sẻ được phép dùng lại. Mỗi dải `<III` chứa firstIndex tính theo phần tử, indexCount và materialSlot từ 0. Các dải liên tiếp, không chồng, phủ đúng I, count dương chia hết cho 3, slot hợp lệ cho từng renderer. Mọi count dương. Kiểm tra phép tính trên u64 có phát hiện tràn trước cấp phát, kết quả phải vừa u32 và khớp đúng chiều dài tệp. Tất cả float hữu hạn. AABB khớp cực trị của vị trí sau lượng tử hóa float32. Không ép kiểu trực tiếp từ struct Swift có padding. V1 chỉ nhận mesh tĩnh đã có normal và UV0. Nếu thiếu thuộc tính bắt buộc hoặc cần skin, morph hay dữ liệu khác, dừng và nâng phiên bản hợp đồng trước khi hỗ trợ.

## Tài liệu

Dự án theo [XcodeGen Project Spec](https://github.com/yonaskolb/XcodeGen/blob/master/Docs/ProjectSpec.md). Workflow dùng [runner macOS](https://docs.github.com/en/actions/reference/runners/github-hosted-runners) và [upload-artifact](https://github.com/actions/upload-artifact). Kiểm tra thiết bị theo [Metal](https://developer.apple.com/documentation/metal/mtlcreatesystemdefaultdevice%28%29) và [ký ứng dụng](https://developer.apple.com/support/code-signing/).
