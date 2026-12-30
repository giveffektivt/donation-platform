import { redirect } from "next/navigation";

export default function PasskeysRedirect() {
  redirect("/admin?vis=adgangsnoegler");
}
