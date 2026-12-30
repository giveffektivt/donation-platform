import { signOut } from "./actions";

export function ProfileMenu({ passkeysCurrent }: { passkeysCurrent: boolean }) {
  return (
    <details className="profile-menu">
      <summary aria-label="Profil" title="Profil">
        <svg
          aria-hidden="true"
          width="22"
          height="22"
          viewBox="0 0 24 24"
          fill="none"
          stroke="currentColor"
          strokeWidth="1.5"
          strokeLinecap="round"
        >
          <circle cx="12" cy="8" r="3.5" />
          <path d="M4.5 21v-1a7.5 7.5 0 0 1 15 0v1" />
        </svg>
      </summary>
      <div className="profile-menu-options">
        <a
          href="/admin?vis=adgangsnoegler"
          aria-current={passkeysCurrent ? "page" : undefined}
        >
          Adgangsnøgler
        </a>
        <form action={signOut}>
          <button type="submit">Log ud</button>
        </form>
      </div>
    </details>
  );
}
