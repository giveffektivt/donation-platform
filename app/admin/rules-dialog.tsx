"use client";

import { useRouter } from "next/navigation";
import { useEffect, useId, useRef } from "react";
import { DialogHeading, Notices } from "./submit";

export function RulesDialog({ open, href, children }: {
  open: boolean;
  href: string;
  children: React.ReactNode;
}) {
  const router = useRouter();
  const trigger = useRef<HTMLButtonElement>(null);
  const dialog = useRef<HTMLDialogElement>(null);
  const titleId = useId();

  useEffect(() => {
    const modal = dialog.current;
    if (!modal) return;
    if (open && !modal.open) modal.showModal();
    if (!open && modal.open) modal.close();
  }, [open]);

  return (
    <>
      <button
        ref={trigger}
        type="button"
        className="quiet"
        aria-haspopup="dialog"
        onClick={() => router.replace(`${href}&regler=1`, { scroll: false })}
      >
        Regler
      </button>
      <dialog
        ref={dialog}
        className="admin-dialog rules-dialog"
        aria-labelledby={titleId}
        onClose={() => {
          if (!open) return;
          trigger.current?.focus({ preventScroll: true });
          router.replace(href, { scroll: false });
        }}
      >
        <DialogHeading id={titleId} title="Afstemningsregler" />
        {open && <Notices>{children}</Notices>}
      </dialog>
    </>
  );
}
