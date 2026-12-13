/** A chart axis label that wraps onto more lines instead of being cut to "Prairie Crunch ..."
 * (UX law U7 R5: no label is shortened to fit). For category axes of bar charts. */
const lh = 18

/** The lines a label wraps onto at `chars` characters a line. */
export function wrapLines(text: string, chars: number): string[] {
  const lines: string[] = []
  for (const word of text.split(" ")) {
    const last = lines[lines.length - 1]
    if (last !== undefined && (last + " " + word).length <= chars) lines[lines.length - 1] = last + " " + word
    else lines.push(word)
  }
  return lines
}

/** Height in px for a vertical bar chart whose labels wrap: each row gets room for its
 * longest label plus a gap, so wrapped labels never run into the next row's (on a phone a
 * four-line name needs more than an even share of a fixed height). `extra`: legend, margins. */
export function wrappedChartHeight(names: string[], chars: number, minRow = 56, extra = 56): number {
  const most = Math.max(1, ...names.map((n) => wrapLines(n, chars).length))
  return names.length * Math.max(minRow, most * lh + 20) + extra
}

export function WrapTick(props: { x?: number; y?: number; payload?: { value: string }; chars: number }) {
  const { x = 0, y = 0, payload, chars } = props
  const lines = wrapLines(String(payload?.value ?? ""), chars)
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
