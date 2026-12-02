import Link from 'next/link';
import { ForgotPasswordForm } from '@/components/auth/ForgotPasswordForm';

export const metadata = { title: 'Quên mật khẩu — OCOP Hub' };

export default function ForgotPasswordPage() {
  return (
    <div className="mx-auto max-w-md px-4 py-16">
      <h1 className="mb-6 text-center text-2xl font-bold">Quên mật khẩu</h1>
      <div className="rounded-2xl border border-slate-200 bg-white p-6">
        <p className="mb-4 text-sm text-slate-600">Nhập email tài khoản để nhận liên kết đặt lại mật khẩu.</p>
        <ForgotPasswordForm />
        <p className="mt-4 text-center text-sm text-slate-500">
          <Link href="/login" className="text-emerald-700 hover:underline">Quay lại đăng nhập</Link>
        </p>
      </div>
    </div>
  );
}
