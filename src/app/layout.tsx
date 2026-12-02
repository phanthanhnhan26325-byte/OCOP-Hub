import type { Metadata } from "next";
import "./globals.css";
import { SiteHeader } from "@/components/shared/SiteHeader";

export const metadata: Metadata = {
  title: "OCOP Hub — Sản phẩm OCOP & Workshop",
  description: "Nền tảng thương mại điện tử sản phẩm OCOP và đặt lịch workshop",
};

export default function RootLayout({ children }: LayoutProps<"/">) {
  return (
    <html lang="vi" data-scroll-behavior="smooth" className="h-full antialiased">
      <body className="min-h-full flex flex-col">
        <SiteHeader />
        <main className="flex-1">{children}</main>
        <footer className="border-t border-slate-200 bg-white py-8 text-center text-sm text-slate-500">
          © {new Date().getFullYear()} OCOP Hub — Kết nối sản phẩm OCOP Việt Nam
        </footer>
      </body>
    </html>
  );
}
