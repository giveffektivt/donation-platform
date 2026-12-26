import { Logo } from "../logo";

export default function SignedOut() {
  return (
    <>
      <header>
        <div className="bar">
          <a className="brand" href="/admin">
            <Logo />
          </a>
        </div>
      </header>
      <main>
        <h1>Du er logget ud</h1>
        <a className="button primary" href="/admin/login">
          Log ind igen
        </a>
      </main>
    </>
  );
}
