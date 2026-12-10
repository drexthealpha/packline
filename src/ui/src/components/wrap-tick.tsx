/** A chart axis label that wraps onto more lines instead of being cut to "Prairie Crunch ..."
 * (UX law U7 R5: no label is shortened to fit). For category axes of bar charts. */
export function WrapTick(props: { x?: number; y?: number; payload?: { value: string }; chars: number }) {
  const { x = 0, y = 0, payload, chars } = props
  const lines: string[] = []
  for (const word of String(payload?.value ?? "").split(" ")) {
    const last = lines[lines.length - 1]
    if (last !== undefined && (last + " " + word).length <= chars) lines[lines.length - 1] = last + " " + word
    else lines.push(word)
  }
  const lh = 18
  return (
    <text x={x} y={y - ((lines.length - 1) * lh) / 2} textAnchor="end" dominantBaseline="middle" className="fill-muted-foreground" style={{ fontSize: "1rem" }}>
      {lines.map((l, i) => (
        <tspan key={i} x={x - 6} dy={i === 0 ? 0 : lh}>
          {l}
        </tspan>
      ))}
    </text>
  )
}
