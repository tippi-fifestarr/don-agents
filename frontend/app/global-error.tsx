"use client";

export default function GlobalError({
  error,
  reset,
}: {
  error: Error & { digest?: string };
  reset: () => void;
}) {
  return (
    <html>
      <body style={{ background: "#0a0a0f", color: "#e0e0e0", fontFamily: "monospace", padding: "2rem" }}>
        <h2>Something went wrong</h2>
        <p>{error.message}</p>
        <button onClick={() => reset()} style={{ padding: "0.5rem 1rem", cursor: "pointer" }}>
          Try again
        </button>
      </body>
    </html>
  );
}
