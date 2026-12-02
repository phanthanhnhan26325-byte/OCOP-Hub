# OCOP Hub

Nền tảng thương mại điện tử đa nhà bán (multi-vendor) cho sản phẩm OCOP, tích hợp hệ thống đăng ký & đặt lịch workshop.

## Stack

- **Frontend/Backend:** Next.js (App Router) + TypeScript + Tailwind CSS
- **Database:** PostgreSQL (Supabase) + Row Level Security
- **Auth:** Supabase Auth (cookie-based SSR)
- **Payment:** Module abstraction (`PaymentProvider`) — tích hợp thanh toán SePay trực tiếp kèm IPN/webhook; mock sandbox vẫn được giữ cho môi trường thử nghiệm

## Setup

1. **Environment**

```bash
cp .env.example .env.local
# điền NEXT_PUBLIC_SUPABASE_URL, NEXT_PUBLIC_SUPABASE_ANON_KEY, SUPABASE_SERVICE_ROLE_KEY
# PAYMENT_WEBHOOK_SECRET: chuỗi ngẫu nhiên dài
```

Để cấu hình thanh toán SePay, đặt `PAYMENT_PROVIDER=sepay`, `SEPAY_ENV=production`, `SEPAY_MERCHANT_ID` và `SEPAY_SECRET_KEY` trong `.env.local` hoặc biến môi trường của máy chủ. Cấu hình IPN trên SePay trỏ đến `https://<domain>/api/payments/webhook/sepay`, chọn xác thực Secret Key và đặt giá trị đó vào `SEPAY_IPN_SECRET` (tách biệt với `SEPAY_SECRET_KEY` dùng cho checkout). Không đưa các khóa bí mật lên client hoặc commit vào Git. Hệ thống chỉ tự xác nhận sau khi IPN hợp lệ, trạng thái giao dịch thành công, mã hóa đơn khớp và số tiền được đối chiếu; không tin frontend redirect.

2. **Database**

Áp dụng các migration trong `supabase/migrations/` theo thứ tự:

- `0001_schema.sql` — bảng, enum, trigger
- `0002_rls.sql` — Row Level Security
- `0003_functions.sql` — RPC: `checkout`, `register_workshop`, `apply_payment_success`, `expire_holds`, `generate_settlement`, ...
- `0004_customer_profile.sql` — hồ sơ khách hàng và ảnh đại diện
- `0005_product_workflow.sql` — quyền tạo, gửi duyệt, xem ảnh và quản trị sản phẩm
- `0006_partner_workflow_notifications.sql` — quyền tạo workshop và thông báo sản phẩm, workshop, đơn hàng
- `0007_product_image_uploads.sql` — bucket ảnh sản phẩm PNG/JPG, giới hạn 5 MB mỗi ảnh
- `0008_product_variants.sql` — biến thể khối lượng có giá riêng và checkout theo biến thể
- `0009_product_categories.sql` — danh mục sản phẩm dạng thanh thả xuống
- `0010_admin_security_hardening.sql` — giới hạn quyền cập nhật hồ sơ, thanh toán và RPC quản trị
- `0011_admin_workflows.sql` — RPC giao dịch cho duyệt hồ sơ/sản phẩm/workshop, đối soát và dashboard
- `0012_central_inventory.sql` — tồn kho vật lý trung tâm và lịch sử nhập/xuất
- `0013_inventory_sync_and_product_notifications.sql` — đồng bộ kho khi retry thanh toán và thông báo kết quả duyệt sản phẩm
- `0014_atomic_manual_refunds.sql` — ghi nhận hoàn tiền thủ công trong một giao dịch
- `0015_admin_fee_configuration.sql` — cấu hình phiên bản phí có audit log
- `0016_admin_product_categories.sql` — quản trị danh mục có audit log
- `0017_inventory_movement_accuracy.sql` — bảo đảm nhật ký giữ chỗ ghi đúng tồn kho trước/sau
- `0018_admin_workshop_sessions.sql` — mở/đóng đăng ký buổi workshop có kiểm soát trạng thái và audit log
- Các migration `0019`–`0032` cũng phải được áp dụng theo thứ tự tên trước migration tiếp theo
- `0033_customer_order_actions.sql` — khách xác nhận hoàn thành/hủy đơn, luồng trả hàng có ảnh riêng tư và hàng đợi hoàn tiền
- `0034_selected_cart_checkout.sql` — checkout theo các sản phẩm khách chọn; sản phẩm khác vẫn giữ trong giỏ
- `0035_customer_checkout_contact.sql` — lưu địa chỉ giao hàng mặc định và số liên hệ khách hàng
- `0036_partner_settlement_requests.sql` — tài khoản nhận tiền riêng tư, yêu cầu đối soát theo kỳ, duyệt/chi trả thủ công kèm chứng từ riêng tư; phí nền tảng mặc định 10% nếu chưa có cấu hình toàn sàn
- `0037_verified_reviews.sql` — đánh giá công khai có xác minh cho sản phẩm đã giao và workshop đã tham gia; thông tin khách hàng được ẩn danh
- `0038_default_platform_commission.sql` — bảo đảm checkout áp dụng hoa hồng mặc định 10% khi không tìm thấy cấu hình phí hiệu lực
- `0039_backfill_platform_commission.sql` — tính bổ sung hoa hồng cho đơn đủ điều kiện đã lưu 0₫, cập nhật biên bản đối soát và tính lại số tiền phải trả
- `0044_auto_accept_paid_orders.sql` — tự động tiếp nhận đơn doanh nghiệp sau khi thanh toán được xác minh; đồng bộ lại đơn đang chờ xử lý

### Số liên hệ và địa chỉ giao hàng

- Checkout lấy địa chỉ mặc định đã lưu, hoặc địa chỉ từ đơn gần nhất; khách có thể sửa trước khi đặt hàng. Tỉnh/thành và xã/phường được chọn từ danh mục tĩnh trong `src/data/vietnam-administrative-units.json`; địa chỉ nhà/thôn/tổ vẫn cần nhập.
- Số điện thoại liên hệ chỉ được kiểm tra định dạng di động Việt Nam; checkout **không gửi OTP và không xác minh quyền sở hữu số**. Khách có thể cập nhật số liên hệ trong hồ sơ hoặc khi đặt hàng. Không bật Supabase Phone Auth hay cấu hình SMS provider chỉ để dùng checkout.
- Danh mục địa giới là dữ liệu tham khảo CC BY 4.0, từ [Địa Chỉ Việt — Dữ liệu mở](https://diachiviet.com/du-lieu-mo/) và [HuyChuong/vietnam-administrative-units](https://github.com/HuyChuong/vietnam-administrative-units/tree/17bc7dd44aa71b1aff671664c6ccb2bd21ed5e32). Đây không thay thế văn bản pháp quy; cần cập nhật/đối chiếu với nguồn chính thức khi địa giới thay đổi.

Trước khi áp dụng `0012_central_inventory.sql`, cần chờ hoặc xử lý hết các đơn đang giữ chỗ (`reserved_qty > 0`); migration sẽ dừng nếu còn giữ chỗ. Migration lưu số lượng đối tác khai báo cũ vào `legacy_partner_declared_qty` nhưng khởi tạo tồn kho vật lý bằng **0**. Sau khi áp dụng, quản trị viên phải kiểm kê và ghi nhận tồn kho mở đầu tại **Admin → Kho trung tâm**; sản phẩm chỉ có thể bán khi đã có tồn kho thực tế.

Chỉ áp dụng migration sau khi đã sao lưu và kiểm tra trên môi trường phù hợp. Không chạy migration lên cơ sở dữ liệu production khi chưa được phê duyệt và chưa xử lý các điều kiện vận hành nêu trên.

3. **Seed Admin**

```bash
npm run seed:admin   # ADMIN_EMAIL/ADMIN_PASSWORD qua env (mặc định admin@ocop.hub / ChangeMe@123456)
```

> Admin **không** đăng ký công khai — chỉ sinh từ script này.

4. **Chạy dev**

```bash
npm install
npm run dev
```

## Nguyên tắc nghiệp vụ cốt lõi

- **Kho trung tâm:** `inventory_balances` là số lượng vật lý; `product_availability` là projection cho storefront, gồm số lượng thực tế và phần đang giữ chỗ. Chỉ quản trị viên được nhập/xuất/điều chỉnh và mọi thay đổi được lưu lịch sử.
- **Đơn nhiều doanh nghiệp:** 1 Parent Order → N Sub-orders theo Partner; **1 payment** gắn Parent Order.
- **Đặt hàng từ giỏ:** khách chọn từng sản phẩm hoặc chọn tất cả; checkout chỉ tạo đơn, giữ tồn kho và xóa khỏi giỏ các sản phẩm đã chọn.
- **Đánh giá đã xác minh:** khách đánh giá sản phẩm sau khi đơn đã giao/hoàn tất và workshop sau khi đã tham gia; mỗi dòng hàng/đăng ký có một đánh giá có thể cập nhật. Điểm sao và nhận xét được công khai, tên hiển thị được ẩn danh.
- **Xác nhận đơn:** trước khi giao khách có thể hủy; sau khi giao chỉ khách hàng được xác nhận hoàn thành hoặc gửi yêu cầu trả hàng. Doanh nghiệp duyệt yêu cầu, khách báo đã gửi hàng, doanh nghiệp xác nhận nhận lại hàng rồi mới đưa khoản tiền vào hàng đợi hoàn.
- **Thanh toán:** trạng thái `PAID` chỉ đến từ **webhook đã xác thực chữ ký + số tiền** — không tin frontend redirect; chống trùng bằng unique `payment_events.event_id` + CAS state transition.
- **Workshop:** đăng ký theo **buổi cụ thể** (session), giữ chỗ chỗ ngồi原子 (`register_workshop` RPC), hết hạn thanh toán → trả chỗ (`expire_holds` cron).
- **Phân quyền 3 tầng:** proxy (redirect) → service (`requireRole/requireApprovedPartner`) → RLS.
- **Đối soát doanh nghiệp:** doanh nghiệp lưu tài khoản nhận tiền riêng tư và yêu cầu đối soát cho tháng đã kết thúc. Snapshot dùng doanh thu, phí sàn đã ghi nhận trên đơn, hoàn tiền và điều chỉnh; mặc định phí toàn sàn là 10% nếu chưa có cấu hình, còn cấu hình riêng của doanh nghiệp vẫn được tôn trọng. Việc đổi cấu hình không hồi tố đơn cũ; riêng các đơn đủ điều kiện trước đây bị lưu phí 0 do thiếu cấu hình sẽ được migration `0039` tính bổ sung và ghi nhật ký điều chỉnh. Admin duyệt số tiền sau khi trừ phí sàn, chuyển khoản thủ công, rồi tải chứng từ JPG/PNG/PDF (tối đa 5 MB) và mã giao dịch; trạng thái chỉ thành `PAID` sau khi ghi nhận đủ các bước này. Hệ thống không tự chuyển tiền.
- **Hoàn tiền/chi trả:** chưa có tích hợp ngân hàng/cổng hoàn tiền thật. Yêu cầu hoàn được xếp hàng; quản trị viên chỉ ghi nhận hoàn tiền sau khi chuyển tiền bên ngoài và nhập mã tham chiếu đối soát. Trạng thái chờ không có nghĩa tiền đã được chuyển.

## Cron

Gọi định kỳ (Vercel Cron hoặc scheduler):

```
POST /api/cron/payments-maintenance
Authorization: Bearer $CRON_SECRET
```

Giải phóng hold hết hạn + retry sync `PENDING_SYNC`.

## 5. Triển khai dự án

### 5.1. Quy trình xây dựng và triển khai hệ thống

Trên cơ sở các yêu cầu nghiệp vụ được xác định trong BRD và đặc tả chức năng trong PRD, nhóm xây dựng OCOP Hub dưới hình thức ứng dụng thương mại điện tử đa nhà bán kết hợp đăng ký workshop trên cùng một nền tảng.

Hệ thống được phát triển bằng Next.js 16, React 19 và TypeScript trong môi trường Visual Studio Code. Supabase được sử dụng để cung cấp cơ sở dữ liệu PostgreSQL, xác thực người dùng và các chính sách Row Level Security. Mã nguồn được lưu trữ, quản lý phiên bản bằng GitHub và triển khai trên Render để người dùng truy cập website qua Internet.

Quá trình xây dựng gồm các giai đoạn: thiết lập môi trường Next.js; phát triển giao diện và xử lý phía máy chủ; xây dựng cơ sở dữ liệu PostgreSQL và kết nối Supabase; kiểm tra phân quyền; quản lý mã nguồn; triển khai công khai; và kiểm tra vận hành.

#### Nhiệm vụ 1: Thiết lập môi trường và phát triển ứng dụng web

Nhóm sử dụng Visual Studio Code làm môi trường lập trình và npm để quản lý thư viện. Mã nguồn được tổ chức theo cấu trúc Next.js App Router; phần giao diện xử lý thao tác của người dùng, còn Route Handlers và Server Components tiếp nhận yêu cầu, xử lý nghiệp vụ và trao đổi dữ liệu với Supabase.

Ứng dụng được phát triển theo hướng kết nối giao diện với dữ liệu thật thay vì chỉ hiển thị trang tĩnh. Các lệnh `npm run dev`, `npm run build`, `npm run typecheck` và `npm run lint` được sử dụng để chạy thử, xây dựng và kiểm tra mã nguồn trước khi triển khai.

#### Nhiệm vụ 2: Hiện thực hóa cơ sở dữ liệu và kết nối ứng dụng

Nhóm sử dụng Supabase, nền tảng cung cấp cơ sở dữ liệu PostgreSQL trên đám mây, để hiện thực hóa mô hình dữ liệu. Các migration trong thư mục `supabase/migrations/` được áp dụng theo thứ tự để tạo bảng, enum, khóa, ràng buộc, hàm RPC, trigger và chính sách Row Level Security.

Khi nhận yêu cầu từ trình duyệt, ứng dụng thực hiện thao tác đọc hoặc ghi dữ liệu, sau đó chuyển kết quả trở lại giao diện. Luồng checkout tạo đơn và giữ tồn kho; luồng workshop xác nhận buổi cụ thể, giữ chỗ và xử lý hết hạn thanh toán. Khi thay đổi cấu trúc dữ liệu, migration cần được kiểm tra tương thích với bản ghi đã tồn tại để hạn chế ảnh hưởng đến dữ liệu production.

Thông tin kết nối và khóa bí mật được quản lý bằng biến môi trường, gồm các giá trị như `NEXT_PUBLIC_SUPABASE_URL`, `NEXT_PUBLIC_SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`, `PAYMENT_WEBHOOK_SECRET`, `SEPAY_SECRET_KEY`, `SEPAY_IPN_SECRET` và `CRON_SECRET`. Các khóa bí mật chỉ được cấu hình phía máy chủ hoặc trong môi trường triển khai, không đưa vào mã nguồn hoặc biến `NEXT_PUBLIC_*`.

#### Nhiệm vụ 3: Hỗ trợ phát triển bằng công cụ AI

Trong quá trình phát triển, nhóm có thể sử dụng công cụ AI để đề xuất đoạn mã, giải thích lỗi, gợi ý truy vấn SQL và hỗ trợ kiểm tra luồng tích hợp. Các đề xuất được đối chiếu với mã nguồn hiện tại, kiểm tra trên môi trường Visual Studio Code và chạy thử trước khi áp dụng.

AI hỗ trợ lập trình không đồng nghĩa với việc tích hợp chatbot hoặc chức năng quyết định tự động vào OCOP Hub. Mọi thao tác liên quan đến dữ liệu, thanh toán, phân quyền, tồn kho và giao dịch vẫn cần được kiểm tra theo nghiệp vụ và chính sách bảo mật.

#### Nhiệm vụ 4: Quản lý mã nguồn và triển khai website công khai

Sau khi phát triển ứng dụng, mã nguồn được đưa lên GitHub. Repository đóng vai trò lưu trữ tập trung mã nguồn, migration, cấu hình mẫu và tài liệu. Git hỗ trợ ghi nhận thay đổi bằng commit và đồng bộ phiên bản bằng push.

Ứng dụng được triển khai trên Render dưới dạng Next.js Web Service. Quy trình triển khai gồm kết nối repository GitHub, chọn nhánh cần triển khai, cấu hình biến môi trường và thiết lập lệnh cài đặt, xây dựng và khởi chạy. Biến môi trường Supabase và khóa bí mật được nhập trên Render thay vì lưu trong repository.

Luồng triển khai:

```text
Visual Studio Code / Next.js
            ↓
GitHub (mã nguồn và migration)
            ↓
Render (máy chủ ứng dụng)
            ↓
Người dùng truy cập bằng trình duyệt HTTPS
            ↓
Supabase (PostgreSQL, Auth và RLS)
```

Render và Supabase là các thành phần độc lập: Render vận hành ứng dụng, trong khi Supabase duy trì dữ liệu. Khi cập nhật mã nguồn, nhóm triển khai lại ứng dụng trên Render nhưng không làm mất dữ liệu Supabase. Mọi thay đổi migration cần được sao lưu và kiểm tra trước khi áp dụng lên production.

Kết quả triển khai được công bố tại địa chỉ: [https://ocop-hub.onrender.com](https://ocop-hub.onrender.com/)

#### Nhiệm vụ 5: Kiểm tra vận hành và khai thác dữ liệu

Sau khi triển khai, công việc kiểm tra tập trung vào khả năng truy cập, khả năng khởi động ứng dụng, đăng nhập theo từng vai trò và liên kết giao diện với cơ sở dữ liệu. Nhóm có thể sử dụng nhật ký Render để xác định lỗi cài đặt, khởi động hoặc xử lý yêu cầu; đồng thời đối chiếu dữ liệu trên Supabase với kết quả hiển thị trên website.

Kiểm thử cần thực hiện trên các vai trò khách hàng, doanh nghiệp và quản trị viên. Kết quả phải được ghi nhận bằng dữ liệu, ảnh chụp, nhật ký hoặc biên bản kiểm thử thay vì suy ra từ việc website đã được công bố.

Dữ liệu phát sinh có thể được truy vấn trong Supabase SQL Editor để lọc, liên kết và tổng hợp thông tin về khách hàng, đơn hàng, workshop, thanh toán, tồn kho và đối soát. Các kết quả có thể xuất CSV để phân tích bằng Excel hoặc Power BI.

Khi tổng hợp tài chính, cần phân biệt tổng giá trị giao dịch trên nền tảng, doanh thu thực nhận, hoa hồng và số tiền doanh nghiệp được đối soát. Báo cáo không sử dụng dữ liệu cá nhân không cần thiết.

**Lưu ý về thanh toán:** hệ thống đã tích hợp SePay để tạo checkout và nhận kết quả thanh toán qua IPN/webhook. Trạng thái đơn được cập nhật chỉ sau khi dữ liệu IPN được xác thực và đối chiếu số tiền, mã giao dịch cùng trạng thái thanh toán. Chưa có tích hợp cổng hoàn tiền tự động; yêu cầu hoàn tiền và chi trả đối soát vẫn được quản trị viên ghi nhận thủ công sau khi chuyển tiền ở bên ngoài.

### 5.2. Kết quả triển khai hệ thống

Website OCOP Hub đã được triển khai công khai tại địa chỉ [https://ocop-hub.onrender.com](https://ocop-hub.onrender.com/). Ứng dụng kết nối với Supabase để lưu trữ tài khoản, hồ sơ doanh nghiệp, sản phẩm, giỏ hàng, đơn hàng, đăng ký workshop, tồn kho, đánh giá và dữ liệu đối soát.

Hệ thống có các nhóm chức năng sau:

- Khách hàng: xem sản phẩm, quản lý giỏ hàng, đặt hàng, đăng ký workshop, theo dõi đơn hàng và gửi đánh giá sau điều kiện đủ.
- Doanh nghiệp: quản lý sản phẩm trong phạm vi duyệt, xử lý đơn hàng, tạo workshop theo phiên, theo dõi đơn và yêu cầu đối soát.
- Quản trị viên: duyệt hồ sơ doanh nghiệp, sản phẩm và workshop; quản lý kho trung tâm; đối soát giao dịch; xử lý các yêu cầu hoàn tiền thủ công.

Thanh toán trực tuyến của OCOP Hub được triển khai bằng SePay, trong đó hệ thống tạo form checkout, chuyển khách đến cổng thanh toán và nhận kết quả qua IPN/webhook để cập nhật trạng thái đơn hàng. Luồng thanh toán có cơ chế chống xử lý trùng lặp; giao dịch chỉ được ghi nhận thành công sau khi dữ liệu nhận từ SePay được xác thực và khớp với đơn thanh toán.

Mức hoàn thành của từng chức năng cần được xác nhận theo kết quả kiểm thử thực tế. Báo cáo nên kèm ảnh chụp giao diện thanh toán SePay, kết quả IPN/webhook, ảnh nhật ký triển khai Render, kết quả truy vấn Supabase và bảng danh mục ca kiểm thử.

## Cấu trúc

```
src/app          — route groups: customer (mặc định), /partner, /admin, /pay/mock
src/modules      — nghiệp vụ: auth, orders, payments, ...
src/lib         — env, supabase clients, rbac, errors
src/components   — UI theo khu vực
supabase/        — migrations
scripts/         — seed admin
```
