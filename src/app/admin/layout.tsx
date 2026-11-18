import "@fontsource-variable/inter";
import "@fontsource-variable/jetbrains-mono";
import "../globals.css";
import type { Metadata } from "next";

export const metadata: Metadata = {
  title: { default: "Admin OS · SH!VA", template: "%s · Admin OS" },
  robots: { index: false, follow: false },
};

// Admin is locale-independent and always rendered per request.
export const dynamic = "force-dynamic";

export default function AdminRootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en" dir="ltr">
      <body className="min-h-dvh">{children}</body>
    </html>
  );
}
