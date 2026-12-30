import { Logo } from "./logo";
import { ProfileMenu } from "./profile-menu";

export const adminTabs = {
  oversigt: "Oversigt",
  afstem: "Afstem",
  historik: "Posteringer",
  overfoersler: "Overførsler",
  gavebreve: "Gavebreve",
  skat: "SKAT",
};

export function AdminHeader({
  current,
  outstanding,
  missingDeduction,
}: {
  current: keyof typeof adminTabs | "adgangsnoegler";
  outstanding?: number;
  missingDeduction: boolean;
}) {
  return (
    <header>
      <div className="bar">
        <a className="brand" href="/admin">
          <Logo />
        </a>
        <nav>
          {Object.entries(adminTabs).map(([key, title]) => (
            <a
              key={key}
              aria-current={current === key ? "page" : undefined}
              href={`/admin?vis=${key}`}
            >
              {title}
              {key === "afstem" && !!outstanding && <em>{outstanding}</em>}
              {key === "skat" && missingDeduction && <em>1</em>}
            </a>
          ))}
        </nav>
        <ProfileMenu passkeysCurrent={current === "adgangsnoegler"} />
      </div>
    </header>
  );
}
