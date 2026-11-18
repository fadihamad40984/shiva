import { AlertTriangle } from "lucide-react";

export function SetupNotice({ title, body }: { title: string; body: string }) {
  return (
    <div role="status" className="mx-auto my-16 max-w-xl rounded-[var(--shiva-radius)] border border-warning/40 bg-warning/10 p-6">
      <div className="flex items-center gap-2 font-semibold text-warning">
        <AlertTriangle aria-hidden className="size-5" /> {title}
      </div>
      <p className="mt-2 text-sm text-muted">{body}</p>
    </div>
  );
}
