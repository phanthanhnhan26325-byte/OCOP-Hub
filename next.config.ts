import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  allowedDevOrigins: ['century-wonderful-describing-built.trycloudflare.com'],
  // Ứng dụng dùng auth cookie theo request → tắt cacheComponents để dùng route segment config `dynamic`
  cacheComponents: false,
  experimental: {
    agentUpgrade: false,
  },
  turbopack: {
    rules: {
      "*.css": {
        loaders: ["@tailwindcss/turbopack"],
        as: "*.css",
      },
    },
  },
};

export default nextConfig;
