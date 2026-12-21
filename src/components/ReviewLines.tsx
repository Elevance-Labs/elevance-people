import type { ReactNode } from 'react'
import { Box, Divider, MenuItem, Paper, Stack, TextField, ToggleButton, ToggleButtonGroup, Typography } from '@mui/material'
import CheckCircleIcon from '@mui/icons-material/CheckCircle'
import CancelIcon from '@mui/icons-material/Cancel'
import { lineKey } from '../lib/performance'
import type { ReviewExpectation, ReviewKpi } from '../lib/types'

// What a month is rated on, shared by the manager's review and the employee's
// self-rating: the same KPIs, expectations and goal progress, to fill in or
// to read, with the other's ratings beside them once both are in.

export const RATING_HINT = '1 well below · 2 below · 3 meets · 4 above · 5 well above expectations'

export function Block({ title, subtitle, children }: { title: string; subtitle?: string; children: ReactNode }) {
  return (
    <Paper variant="outlined" component="section" aria-label={title} sx={{ p: { xs: 2, sm: 3 } }}>
      <Typography variant="subtitle1" component="h2" sx={{ fontWeight: 600 }}>
        {title}
      </Typography>
      {subtitle && (
        <Typography variant="body2" sx={{ color: 'text.secondary' }}>
          {subtitle}
        </Typography>
      )}
      <Stack spacing={2.5} divider={<Divider flexItem />} sx={{ mt: 2 }}>
        {children}
      </Stack>
    </Paper>
  )
}

export function Text({ value }: { value: string | null }) {
  return (
    <Typography variant="body2" sx={{ whiteSpace: 'pre-wrap', overflowWrap: 'anywhere', color: value ? undefined : 'text.secondary' }}>
      {value || '—'}
    </Typography>
  )
}

// The other side's rating of the same line, under it.
function Other<T extends { note: string | null }>({ label, line, show }: { label: string; line?: T; show: (line: T) => string }) {
  return (
    <Box sx={{ mt: 1.5, pl: 1.5, borderLeft: 3, borderColor: 'divider' }}>
      <Typography variant="body2" sx={{ color: 'text.secondary' }}>
        {label}:{' '}
        <Box component="span" sx={{ fontWeight: 600, color: 'text.primary' }}>
          {line ? show(line) : 'not rated'}
        </Box>
      </Typography>
      {line?.note && <Text value={line.note} />}
    </Box>
  )
}

interface LinesProps<T> {
  editable: boolean
  // The review needs a note for a low rating; a self-rating doesn't.
  notesRequired?: boolean
  onChange: (index: number, change: Partial<T>) => void
  // The same lines as the other side rated them, and whose they are.
  other?: { label: string; lines: T[] } | null
}

export function KpiLines({ kpis, editable, notesRequired, onChange, other }: LinesProps<ReviewKpi> & { kpis: ReviewKpi[] }) {
  return (
    <Stack spacing={2.5} divider={<Divider flexItem />}>
      {kpis.map((k, i) => (
        <Box key={k.id} component="section" aria-label={k.name}>
          <Stack direction={{ xs: 'column', sm: 'row' }} spacing={2} sx={{ alignItems: { sm: 'flex-start' } }}>
            <Box sx={{ flexGrow: 1, minWidth: 0 }}>
              <Typography sx={{ fontWeight: 500 }}>{k.name}</Typography>
              <Typography variant="body2" sx={{ color: 'text.secondary' }}>
                {[k.target && `Target: ${k.target}`, k.weight != null && `Weight ${Number(k.weight)}%`, k.description]
                  .filter(Boolean)
                  .join(' · ')}
              </Typography>
            </Box>
            {editable ? (
              <ToggleButtonGroup
                exclusive
                size="small"
                value={k.rating}
                onChange={(_, value: number | null) => value != null && onChange(i, { rating: value })}
                aria-label={`Rating for ${k.name}`}
              >
                {[1, 2, 3, 4, 5].map((n) => (
                  <ToggleButton key={n} value={n} sx={{ width: 40 }}>
                    {n}
                  </ToggleButton>
                ))}
              </ToggleButtonGroup>
            ) : (
              <Typography variant="h6" component="p" sx={{ flexShrink: 0 }}>
                {k.rating ?? '—'}
                <Typography component="span" variant="body2" sx={{ color: 'text.secondary' }}>
                  {' '}/ 5
                </Typography>
              </Typography>
            )}
          </Stack>
          {editable ? (
            <TextField
              label="Note"
              fullWidth
              multiline
              minRows={1}
              required={notesRequired && k.rating != null && k.rating <= 2}
              helperText={notesRequired && k.rating != null && k.rating <= 2 ? 'Needed for a rating of 1 or 2' : undefined}
              value={k.note ?? ''}
              onChange={(e) => onChange(i, { note: e.target.value })}
              sx={{ mt: 1.5 }}
            />
          ) : (
            k.note && (
              <Box sx={{ mt: 1 }}>
                <Text value={k.note} />
              </Box>
            )
          )}
          {other && (
            <Other
              label={other.label}
              line={other.lines.find((o) => lineKey(o.kpi_id, o.name) === lineKey(k.kpi_id, k.name))}
              show={(o) => (o.rating == null ? '—' : `${o.rating} / 5`)}
            />
          )}
        </Box>
      ))}
      {!kpis.length && <Text value="This designation has no KPIs." />}
    </Stack>
  )
}

export function ExpectationLines({
  expectations,
  editable,
  notesRequired,
  onChange,
  other,
}: LinesProps<ReviewExpectation> & { expectations: ReviewExpectation[] }) {
  return (
    <Stack spacing={2.5} divider={<Divider flexItem />}>
      {expectations.map((x, i) => (
        <Box key={x.id} component="section" aria-label={x.title}>
          <Stack direction={{ xs: 'column', sm: 'row' }} spacing={2} sx={{ alignItems: { sm: 'center' } }}>
            <Typography sx={{ flexGrow: 1, fontWeight: 500 }}>{x.title}</Typography>
            {editable ? (
              <ToggleButtonGroup
                exclusive
                size="small"
                value={x.met}
                onChange={(_, value: boolean | null) => value != null && onChange(i, { met: value })}
                aria-label={`Was "${x.title}" met`}
              >
                <ToggleButton value={true} color="success">
                  Met
                </ToggleButton>
                <ToggleButton value={false} color="error">
                  Not met
                </ToggleButton>
              </ToggleButtonGroup>
            ) : (
              <Stack direction="row" spacing={0.75} sx={{ alignItems: 'center', flexShrink: 0 }}>
                {x.met ? <CheckCircleIcon color="success" fontSize="small" /> : <CancelIcon color="error" fontSize="small" />}
                <Typography variant="body2">{x.met ? 'Met' : 'Not met'}</Typography>
              </Stack>
            )}
          </Stack>
          {editable ? (
            <TextField
              label="Note"
              fullWidth
              multiline
              minRows={1}
              required={notesRequired && x.met === false}
              helperText={notesRequired && x.met === false ? 'Needed when not met' : undefined}
              value={x.note ?? ''}
              onChange={(e) => onChange(i, { note: e.target.value })}
              sx={{ mt: 1.5 }}
            />
          ) : (
            x.note && (
              <Box sx={{ mt: 1 }}>
                <Text value={x.note} />
              </Box>
            )
          )}
          {other && (
            <Other
              label={other.label}
              line={other.lines.find((o) => lineKey(o.expectation_id, o.title) === lineKey(x.expectation_id, x.title))}
              show={(o) => (o.met == null ? '—' : o.met ? 'Met' : 'Not met')}
            />
          )}
        </Box>
      ))}
      {!expectations.length && <Text value="This designation has no expectations." />}
    </Stack>
  )
}

export function GoalProgress({
  goal,
  quarter,
  progress,
  editable,
  onChange,
  other,
}: {
  goal: string
  quarter: string
  progress: number | null
  editable: boolean
  onChange: (progress: number) => void
  other?: { label: string; progress: number | null } | null
}) {
  return (
    <Box>
      <Typography variant="body2" sx={{ color: 'text.secondary' }}>
        {quarter} goal
      </Typography>
      <Text value={goal} />
      {editable ? (
        <TextField
          select
          label="Progress"
          required
          value={progress ?? ''}
          onChange={(e) => onChange(Number(e.target.value))}
          sx={{ mt: 1.5, minWidth: 160 }}
        >
          {Array.from({ length: 11 }, (_, n) => (
            <MenuItem key={n} value={n}>
              {n} / 10
            </MenuItem>
          ))}
        </TextField>
      ) : (
        <Typography sx={{ mt: 1, fontWeight: 500 }}>Progress {progress ?? '—'} / 10</Typography>
      )}
      {other && (
        <Typography variant="body2" sx={{ color: 'text.secondary', mt: 1 }}>
          {other.label}: {other.progress ?? '—'} / 10
        </Typography>
      )}
    </Box>
  )
}
