import Link from "next/link";
import { buttonVariants } from "@/components/ui/button";
import { cn } from "@/lib/utils";

export default function NotFound() {
  return (
    <main className="flex min-h-dvh flex-col items-center justify-center bg-canvas px-6 text-center text-ink">
      <div className="mb-6 flex h-12 w-12 items-center justify-center rounded-2xl border border-hairline-strong bg-card">
        <span
          className="h-4 w-4 rounded-full border-[3.5px] border-record bg-canvas"
          aria-hidden="true"
        />
      </div>
      <p className="font-mono text-xs uppercase tracking-[0.14em] text-ink-muted">
        404
      </p>
      <h1 className="mt-2 text-3xl font-semibold tracking-tight text-ink">
        Page not found
      </h1>
      <p className="mt-2 max-w-sm text-sm text-ink-muted">
        The route you requested does not exist on this site.
      </p>
      <Link
        href="/"
        className={cn(
          buttonVariants({ size: "lg" }),
          "mt-7 h-10 rounded-full bg-ink px-5 text-sm font-medium text-canvas hover:bg-ink/90"
        )}
      >
        Back to Velo
      </Link>
    </main>
  );
}
