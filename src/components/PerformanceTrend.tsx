import { useEffect, useRef, useState } from 'react'
import { Box, Paper, Stack, ToggleButton, ToggleButtonGroup, Typography, useTheme, type Theme } from '@mui/material'
import { formatScore, monthLabel, quarterLabel, shortMonthLabel } from '../lib/performance'
import {
  RATERS,
  RATER_COLORS,
  scoreTrend,
  type Rater,
  type ScoreSources,
  type TrendPoint,
  type TrendStep,
} from '../lib/performanceQuarters'

const raterColor = (theme: Theme, rater: Rater) =>
  rater === 'manager' ? theme.palette.primary.main : RATER_COLORS[theme.palette.mode][rater]

/** The dot that says whose score a number is, in the trend's colours. */
export function RaterDot({ rater }: { rater: Rater }) {
  return (
    <Box
      component="span"
      aria-hidden
      sx={{ width: 8, height: 8, borderRadius: '50%', flexShrink: 0, bgcolor: (t) => raterColor(t, rater) }}
    />
  )
}

// The width a box is laid out at, so a chart draws in real pixels and its
// text stays its true size at any width.
function useWidth(fallback: number) {
  const ref = useRef<HTMLDivElement>(null)
  const [width, setWidth] = useState(fallback)
  useEffect(() => {
    const el = ref.current
    if (!el) return
    const measure = () => el.clientWidth > 0 && setWidth(el.clientWidth)
    measure()
    const observer = new ResizeObserver(measure)
    observer.observe(el)
    return () => observer.disconnect()
  }, [])
  return [ref, width] as const
}

const H = 220
const PAD = { left: 32, right: 40, top: 16, bottom: 28 }
// The least room between two end labels.
const LABEL_GAP = 14

// A line per rater, 1 to 5, over evenly spaced months or quarters: a hairline
// grid at each whole score, 2px lines, ringed markers, and one tooltip listing
// everyone's score on hover or focus anywhere in a month's or quarter's column.
function TrendChart({ points, step }: { points: TrendPoint[]; step: TrendStep }) {
  const theme = useTheme()
  const [active, setActive] = useState<number | null>(null)
  const [box, W] = useWidth(640)
  const name = step === 'month' ? monthLabel : quarterLabel
  const shortName = step === 'month' ? shortMonthLabel : quarterLabel

  const slot = (W - PAD.left - PAD.right) / Math.max(points.length - 1, 1)
  const x = (i: number) => (points.length === 1 ? (PAD.left + W - PAD.right) / 2 : PAD.left + i * slot)
  const y = (score: number) => PAD.top + ((5 - score) * (H - PAD.top - PAD.bottom)) / 4
  const labelEvery = Math.max(1, Math.ceil(60 / slot))
  const ink = theme.palette.text.secondary
  const surface = theme.palette.background.paper

  const lines = RATERS.map(({ key, label }) => ({
    key,
    label,
    color: raterColor(theme, key),
    scored: points.flatMap((p, i) => (p[key] == null ? [] : [{ i, score: p[key] }])),
  })).filter((l) => l.scored.length)
  // Each line's latest score at its end, unless it would sit on another's; the
  // tooltip has them all.
  const ends = lines.reduce<{ key: Rater; score: number }[]>((kept, l) => {
    const end = l.scored.at(-1)!
    const clear = kept.every((k) => Math.abs(y(k.score) - y(end.score)) >= LABEL_GAP)
    return end.i === points.length - 1 && clear ? [...kept, { key: l.key, score: end.score }] : kept
  }, [])

  const scoresOf = (p: TrendPoint) => lines.filter((l) => p[l.key] != null)
  const summary = (p: TrendPoint) =>
    `${name(p.period)}: ${scoresOf(p).map((l) => `${l.label} ${formatScore(p[l.key])} out of 5`).join(', ')}`
  const shown = active == null ? null : points[active]

  return (
    <>
      <Stack direction="row" sx={{ gap: 2, flexWrap: 'wrap', mb: 1 }}>
        {lines.map((l) => (
          <Stack key={l.key} direction="row" spacing={0.75} sx={{ alignItems: 'center' }}>
            <RaterDot rater={l.key} />
            <Typography variant="body2" sx={{ color: 'text.secondary' }}>
              {l.label}
            </Typography>
          </Stack>
        ))}
      </Stack>
      <Box ref={box} sx={{ position: 'relative' }}>
        <svg
          viewBox={`0 0 ${W} ${H}`}
          width={W}
          height={H}
          role="img"
          aria-label={`Scores by ${step}. Latest, ${summary(points.at(-1)!)}`}
          style={{ display: 'block', overflow: 'visible' }}
        >
          {[1, 2, 3, 4, 5].map((s) => (
            <g key={s}>
              <line x1={PAD.left} x2={W - PAD.right} y1={y(s)} y2={y(s)} stroke={theme.palette.divider} strokeWidth={1} />
              <text x={PAD.left - 10} y={y(s)} dy="0.32em" textAnchor="end" fontSize={12} fill={ink}>
                {s}
              </text>
            </g>
          ))}
          {/* Every label while they fit, else every few, always the latest. */}
          {points.map((p, i) =>
            (points.length - 1 - i) % labelEvery ? null : (
              <text key={p.period} x={x(i)} y={H - 6} textAnchor="middle" fontSize={12} fill={ink}>
                {shortName(p.period)}
              </text>
            ),
          )}
          {active != null && (
            <line x1={x(active)} x2={x(active)} y1={PAD.top} y2={H - PAD.bottom} stroke={ink} strokeWidth={1} />
          )}
          {lines.map((l) => (
            <path
              key={l.key}
              d={l.scored.map((p, n) => `${n ? 'L' : 'M'}${x(p.i)},${y(p.score)}`).join(' ')}
              fill="none"
              stroke={l.color}
              strokeWidth={2}
              strokeLinejoin="round"
              strokeLinecap="round"
            />
          ))}
          {/* Drawn from the last, so the manager's marker is on top where they meet. */}
          {[...lines].reverse().map((l) =>
            l.scored.map((p) => (
              <circle
                key={`${l.key}${p.i}`}
                cx={x(p.i)}
                cy={y(p.score)}
                r={active === p.i ? 6 : 4}
                fill={l.color}
                stroke={surface}
                strokeWidth={2}
              />
            )),
          )}
          {ends.map((e) => (
            <text
              key={e.key}
              x={x(points.length - 1) + 10}
              y={y(e.score)}
              dy="0.32em"
              fontSize={12}
              fontWeight={600}
              fill={theme.palette.text.primary}
            >
              {formatScore(e.score)}
            </text>
          ))}
          {points.map((p, i) =>
            scoresOf(p).length ? (
              <g
                key={p.period}
                tabIndex={0}
                role="button"
                aria-label={summary(p)}
                onMouseEnter={() => setActive(i)}
                onMouseLeave={() => setActive(null)}
                onFocus={() => setActive(i)}
                onBlur={() => setActive(null)}
                style={{ outline: 'none', cursor: 'default' }}
              >
                <rect
                  x={x(i) - Math.min(slot, 120) / 2}
                  y={PAD.top - 8}
                  width={Math.min(slot, 120)}
                  height={H - PAD.top - PAD.bottom + 16}
                  fill="transparent"
                />
              </g>
            ) : null,
          )}
        </svg>
        {shown && (
          <Paper
            elevation={3}
            role="tooltip"
            sx={{
              position: 'absolute',
              // Beside the crosshair, on the side with more room, so it covers neither the scores nor the controls above.
              left: x(active!),
              top: PAD.top,
              transform: x(active!) > W / 2 ? 'translateX(calc(-100% - 12px))' : 'translateX(12px)',
              px: 1.25,
              py: 0.75,
              pointerEvents: 'none',
              whiteSpace: 'nowrap',
              zIndex: 1,
            }}
          >
            <Typography variant="caption" sx={{ color: 'text.secondary', display: 'block' }}>
              {name(shown.period)}
            </Typography>
            {scoresOf(shown).map((l) => (
              <Stack key={l.key} direction="row" spacing={0.75} sx={{ alignItems: 'center' }}>
                <RaterDot rater={l.key} />
                <Typography variant="body2" sx={{ fontWeight: 600 }}>
                  {formatScore(shown[l.key])} / 5
                </Typography>
                <Typography variant="body2" sx={{ color: 'text.secondary' }}>
                  {l.label}
                </Typography>
              </Stack>
            ))}
          </Paper>
        )}
      </Box>
    </>
  )
}

/**
 * Someone's scores out of 5 over time, by month or by quarter: their manager's
 * (KPI ratings, weighted), their own, and by quarter their peers'. Give it only
 * what the viewer may see. Nothing until something is scored.
 */
export function PerformanceTrend(sources: ScoreSources) {
  const [step, setStep] = useState<TrendStep>('month')
  const byMonth = scoreTrend(sources, 'month')
  const byQuarter = scoreTrend(sources, 'quarter')
  if (!byQuarter.length) return null
  // Peer reviews alone have no months to show.
  const shownStep = byMonth.length ? step : 'quarter'
  return (
    <Paper variant="outlined" component="section" aria-label="Performance over time" sx={{ p: 2 }}>
      <Stack direction="row" sx={{ alignItems: 'flex-start', flexWrap: 'wrap', gap: 1.5, mb: 1.5 }}>
        <Box sx={{ flexGrow: 1 }}>
          <Typography variant="subtitle1" component="h2" sx={{ fontWeight: 600 }}>
            Performance over time
          </Typography>
          <Typography variant="body2" sx={{ color: 'text.secondary' }}>
            {shownStep === 'month'
              ? 'KPI ratings out of 5, weighted, by month reviewed'
              : 'Average ratings out of 5, by quarter'}
          </Typography>
        </Box>
        {byMonth.length > 0 && (
          <ToggleButtonGroup
            exclusive
            size="small"
            value={step}
            onChange={(_, value: TrendStep | null) => value && setStep(value)}
            aria-label="Show by"
          >
            <ToggleButton value="month" sx={{ px: 1.5 }}>
              Months
            </ToggleButton>
            <ToggleButton value="quarter" sx={{ px: 1.5 }}>
              Quarters
            </ToggleButton>
          </ToggleButtonGroup>
        )}
      </Stack>
      <TrendChart key={shownStep} points={shownStep === 'month' ? byMonth : byQuarter} step={shownStep} />
    </Paper>
  )
}
