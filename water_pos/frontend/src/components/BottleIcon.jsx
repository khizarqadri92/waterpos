// A generic 19-litre bottle. `full` fills it with water; otherwise it's an outline.
export default function BottleIcon({ full = true, size = 22, title }) {
  return (
    <svg
      className={`bottle ${full ? "bottle--full" : "bottle--empty"}`}
      width={size * 0.62}
      height={size}
      viewBox="0 0 31 50"
      role={title ? "img" : "presentation"}
      aria-label={title}
    >
      <path
        className="bottle__glass"
        d="M11 2h9v6c0 1 1 2 3 3 4 2 6 5 6 9v24c0 3-2 4-5 4H7c-3 0-5-1-5-4V20c0-4 2-7 6-9 2-1 3-2 3-3z"
      />
      {full && (
        <path className="bottle__water" d="M4 22c4-2 8 2 12 0s8-2 11 0v22c0 2-1 2.5-3 2.5H7c-2 0-3-.5-3-2.5z" />
      )}
      <rect className="bottle__cap" x="10" y="0.5" width="11" height="4" rx="1.5" />
    </svg>
  );
}
