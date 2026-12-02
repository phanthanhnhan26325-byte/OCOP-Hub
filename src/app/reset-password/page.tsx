import { Suspense } from 'react';
import Link from 'next/link';
import { ResetPasswordForm } from '@/components/auth/ResetPasswordForm';

export const metadata = { title: 'Đặt lại mật khẩu — OCOP Hub' };

export default function ResetPasswordPage() {
  return (
    <div className="mx-auto max-w-md px-4 py-16">
      <h1 className="mb-6 text-center text-2xl font-bold">Đặt lại mật khẩu</h1>
      <div className="rounded-2xl border border-slate-200 bg-white p-6">
        <Suspense>
          <ResetPasswordForm />
        </Suspense>
        <p className="mt-4 text-center text-sm text-slate-500">
          <Link href="/forgot-password" className="text-emerald-700 hover:underline">Yêu cầu liên kết mới</Link>
        </p>
      </div>
    </div>
  );
}
