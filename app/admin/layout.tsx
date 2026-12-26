import "./admin.css";
import { Notices } from "./submit";
export const metadata = {
  title: "Administration · Giv Effektivt",
  robots: { index: false, follow: false },
};
export default function Layout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="da">
      <body>
        <Notices>{children}</Notices>
      </body>
    </html>
  );
}
