"use client";

import { useEffect, useRef, useState } from "react";
import { Menu, X } from "lucide-react";
import { Link, usePathname } from "@/i18n/navigation";

type Item = { id: string; href: string; label: string; external: boolean; newTab: boolean };

export function MobileNav({ items, labels }: { items: Item[]; labels: { open: string; close: string; nav: string } }) {
  const [open, setOpen] = useState(false);
  const pathname = usePathname();
  const btn = useRef<HTMLButtonElement>(null);

  // Close on navigation (render-time state adjustment, no effect needed).
  const [lastPath, setLastPath] = useState(pathname);
  if (pathname !== lastPath) {
    setLastPath(pathname);
    setOpen(false);
  }
  // Close on Escape and return focus to the toggle.
  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") {
        setOpen(false);
        btn.current?.focus();
      }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [open]);

  return (
    <div className="lg:hidden">
      <button
        ref={btn}
        type="button"
        aria-expanded={open}
        aria-controls="mobile-nav"
        aria-label={open ? labels.close : labels.open}
        onClick={() => setOpen((v) => !v)}
        className="inline-flex size-10 items-center justify-center rounded-md border border-line text-fg"
      >
        {open ? <X className="size-5" aria-hidden /> : <Menu className="size-5" aria-hidden />}
      </button>
      {open && (
        <nav id="mobile-nav" aria-label={labels.nav} className="absolute inset-x-0 top-16 border-b border-line bg-bg-2 px-4 pb-6 shadow-2xl">
          <ul className="flex flex-col">
            {items.map((i) => (
              <li key={i.id}>
                {i.external ? (
                  <a href={i.href} target={i.newTab ? "_blank" : undefined} rel="noopener noreferrer" className="block border-b border-line/60 py-3 text-fg">
                    {i.label}
                  </a>
                ) : (
                  <Link href={i.href} className="block border-b border-line/60 py-3 text-fg">
                    {i.label}
                  </Link>
                )}
              </li>
            ))}
          </ul>
        </nav>
      )}
    </div>
  );
}
