import type { Metadata } from "next";
import { Space_Mono, Orbitron } from "next/font/google";
import { Providers } from "./providers";
import "./globals.css";

const spaceMono = Space_Mono({
  variable: "--font-mono",
  subsets: ["latin"],
  weight: ["400", "700"],
});

const orbitron = Orbitron({
  variable: "--font-display",
  subsets: ["latin"],
  weight: ["400", "700", "900"],
});

export const metadata: Metadata = {
  title: "DON Agents — Contributor Registry",
  description:
    "Help build Deal or NOT, earn DONPoints on-chain. Register with roles, contribute on GitHub, get rewarded via Chainlink CRE.",
};

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html lang="en">
      <body
        className={`${spaceMono.variable} ${orbitron.variable} antialiased bg-[#0a0a0f] text-[#e0e0e0] min-h-screen`}
      >
        <Providers>{children}</Providers>
      </body>
    </html>
  );
}
