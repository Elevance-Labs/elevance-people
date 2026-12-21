import { useCallback, useEffect, useState } from 'react'
import { Link, useNavigate } from 'react-router-dom'
import {
  Alert,
  Box,
  Button,
  Chip,
  Divider,
  LinearProgress,
  List,
  ListItemButton,
  ListItemText,
  Paper,
  Stack,
  Table,
  TableBody,
  TableCell,
  TableContainer,
  TableHead,
  TableRow,
  Typography,
} from '@mui/material'
import AddIcon from '@mui/icons-material/Add'
import { useAuth } from '../auth/AuthProvider'
import { supabase } from '../lib/supabase'
import { formatDate, formatDateRange } from '../lib/constants'
import { todayIso } from '../lib/leaves'
import { formatScore } from '../lib/performance'
import {
  PIP_STATUS_COLORS,
  PIP_STATUS_LABELS,
  PIP_WITH_PARTS,
  nextCheckIn,
  pipError,
  pipScores,
  sortPip,
  type PipWithParts,
} from '../lib/pips'
import type { DirectoryEntry, Pip, PipStatus, PipSuggestion } from '../lib/types'
import { PersonAvatar } from './common'

export function PipStatusChip({ status }: { status: PipStatus }) {
  return <Chip size="small" label={PIP_STATUS_LABELS[status]} color={PIP_STATUS_COLORS[status]} />
}

/** The dashboard's banner for someone on a plan; nothing for anyone else. */
export function PipBanner() {
  const { employee } = useAuth()
  const me = employee!.id
  const [pip, setPip] = useState<Pip | null>(null)
  useEffect(() => {
    supabase
      .from('pips')
      .select('id, start_date, end_date, acknowledged_at')
      .eq('employee_id', me)
      .eq('status', 'active')
      .maybeSingle()
      .then(({ data }) => setPip(data as Pip | null))
  }, [me])
  if (!pip) return null
  return (
    <Alert
      severity="warning"
      sx={{ mb: 3 }}
      aria-label="Performance improvement plan"
      action={
        <Button component={Link} to={`/performance/pips/${pip.id}`} color="inherit" size="small">
          View plan
        </Button>
      }
    >
      {pip.start_date > todayIso()
        ? `Your performance improvement plan starts on ${formatDate(pip.start_date)} and runs until ${formatDate(pip.end_date)}.`
        : `You're on a performance improvement plan until ${formatDate(pip.end_date)}.`}
      {!pip.acknowledged_at && ' Read it and confirm that you have.'}
    </Alert>
  )
}

/**
 * One person's plans, on their performance: the current one with its dates,
 * reason and areas, then the past ones. RLS decides which come back. For the
 * employee and their manager it shows only when there is one; HR can also
 * put them on one from here.
 */
export function PipSection({ employeeId, name, canCreate }: { employeeId: string; name?: string; canCreate?: boolean }) {
  const [pips, setPips] = useState<PipWithParts[] | null>(null)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    supabase
      .from('pips')
      .select(PIP_WITH_PARTS)
      .eq('employee_id', employeeId)
      .order('created_at', { ascending: false })
      .then(({ data, error: loadError }) => {
        if (loadError) setError(loadError.message)
        else setPips((data as unknown as PipWithParts[]).map(sortPip))
      })
  }, [employeeId])

  if (error) return <Alert severity="error">{error}</Alert>
  if (!pips || (!pips.length && !canCreate)) return null
  const current = pips.find((p) => p.status === 'draft' || p.status === 'active')
  const past = pips.filter((p) => p !== current)

  return (
    <Box component="section" aria-label="Performance improvement plan">
      <Stack direction="row" sx={{ alignItems: 'center', mb: 1.5, minHeight: 36 }}>
        <Typography variant="h6" component="h2" sx={{ flexGrow: 1 }}>
          Performance improvement plan
        </Typography>
        {canCreate && !current && (
          <Button component={Link} to={`/performance/pips/new?employee=${employeeId}`} startIcon={<AddIcon />}>
            Put on a PIP
          </Button>
        )}
      </Stack>
      <Paper variant="outlined">
        {current && (
          <Box sx={{ p: { xs: 2, sm: 3 } }}>
            <Stack direction="row" spacing={1.5} sx={{ alignItems: 'center', flexWrap: 'wrap', rowGap: 1 }}>
              <Typography sx={{ fontWeight: 600 }}>{formatDateRange(current.start_date, current.end_date)}</Typography>
              <PipStatusChip status={current.status} />
              <Box sx={{ flexGrow: 1 }} />
              <Button component={Link} to={`/performance/pips/${current.id}`} variant="contained" size="small">
                {current.status === 'draft' ? 'Continue' : 'View plan'}
              </Button>
            </Stack>
            <Typography variant="body2" sx={{ color: 'text.secondary', mt: 2 }}>
              Reason
            </Typography>
            <Typography variant="body2" sx={{ whiteSpace: 'pre-wrap', overflowWrap: 'anywhere' }}>
              {current.reason}
            </Typography>
            <Typography variant="body2" sx={{ color: 'text.secondary', mt: 2 }}>
              Areas for improvement
            </Typography>
            <Box component="ul" sx={{ m: 0, pl: 2.5 }}>
              {current.areas.map((a) => (
                <Typography component="li" key={a.id} variant="body2" sx={{ overflowWrap: 'anywhere' }}>
                  <strong>{a.title}</strong>: {a.target}
                </Typography>
              ))}
            </Box>
          </Box>
        )}
        {current && past.length > 0 && <Divider />}
        {past.length > 0 && (
          <List disablePadding>
            {past.map((p, i) => (
              <ListItemButton key={p.id} component={Link} to={`/performance/pips/${p.id}`} divider={i < past.length - 1}>
                <ListItemText
                  primary={formatDateRange(p.start_date, p.end_date)}
                  secondary={p.evaluation ?? p.cancel_reason}
                  slotProps={{ secondary: { noWrap: true } }}
                />
                <PipStatusChip status={p.status} />
              </ListItemButton>
            ))}
          </List>
        )}
        {!pips.length && (
          <Typography variant="body2" sx={{ p: 3, textAlign: 'center', color: 'text.secondary' }}>
            {name ? name.trim().split(/\s+/)[0] : 'They'} has never been on one.
          </Typography>
        )}
      </Paper>
    </Box>
  )
}

type PipRow = PipWithParts & { name: string }

/** HR's tab: who might need a plan, the plans under way, and the past ones. */
export function PipAdmin() {
  const [rows, setRows] = useState<PipRow[]>([])
  const [suggestions, setSuggestions] = useState<PipSuggestion[]>([])
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const [dismissing, setDismissing] = useState<string | null>(null)

  const load = useCallback(async () => {
    const [pipsRes, suggestedRes, peopleRes] = await Promise.all([
      supabase.from('pips').select(PIP_WITH_PARTS).order('start_date', { ascending: false }),
      supabase.rpc('pip_suggestions'),
      supabase.from('employee_directory').select('id, full_name'),
    ])
    const failure = pipsRes.error ?? suggestedRes.error ?? peopleRes.error
    if (failure) setError(failure.message)
    else {
      const names = new Map((peopleRes.data as Pick<DirectoryEntry, 'id' | 'full_name'>[]).map((p) => [p.id, p.full_name]))
      setRows(
        (pipsRes.data as unknown as PipWithParts[]).map((p) => ({
          ...sortPip(p),
          name: names.get(p.employee_id) ?? 'Someone no longer here',
        })),
      )
      setSuggestions((suggestedRes.data ?? []) as PipSuggestion[])
    }
    setLoading(false)
  }, [])

  useEffect(() => {
    load()
  }, [load])

  async function dismiss(s: PipSuggestion) {
    setDismissing(s.employee_id)
    setError(null)
    const { error: dismissError } = await supabase.rpc('pip_suggestion_dismiss', { p_employee_id: s.employee_id })
    setDismissing(null)
    if (dismissError) return setError(pipError(dismissError))
    load()
  }

  const open = rows.filter((p) => p.status === 'draft' || p.status === 'active')
  const past = rows.filter((p) => !open.includes(p))

  return (
    <Stack spacing={3}>
      {error && (
        <Alert severity="error" onClose={() => setError(null)}>
          {error}
        </Alert>
      )}
      {loading && <LinearProgress />}
      {suggestions.length > 0 && (
        <Paper variant="outlined" component="section" aria-label="Suggested">
          <Box sx={{ px: 2, pt: 2, pb: 1 }}>
            <Typography variant="subtitle1" component="h2" sx={{ fontWeight: 600 }}>
              Suggested
            </Typography>
            <Typography variant="body2" sx={{ color: 'text.secondary' }}>
              Their manager's KPI ratings average below 50% over their last two reviews. Dismissing hides someone until
              their next review.
            </Typography>
          </Box>
          {suggestions.map((s) => (
            <Box key={s.employee_id} component="section" aria-label={s.full_name}>
              <Divider />
              <Stack direction="row" spacing={1.5} sx={{ px: 2, py: 1.5, alignItems: 'center', flexWrap: 'wrap', rowGap: 1 }}>
                <PersonAvatar name={s.full_name} size={32} />
                <Box sx={{ flexGrow: 1 }}>
                  <Typography variant="body2" sx={{ fontWeight: 500 }}>
                    {s.full_name}
                  </Typography>
                  <Typography variant="caption" sx={{ color: 'text.secondary' }}>
                    {scorePercent(s)} · {formatScore(Number(s.score))} / 5
                  </Typography>
                </Box>
                <Button component={Link} to={`/performance/people/${s.employee_id}`} size="small">
                  Reviews
                </Button>
                <Button size="small" loading={dismissing === s.employee_id} onClick={() => dismiss(s)}>
                  Dismiss
                </Button>
                <Button
                  component={Link}
                  to={`/performance/pips/new?employee=${s.employee_id}`}
                  size="small"
                  variant="contained"
                >
                  Put on a PIP
                </Button>
              </Stack>
            </Box>
          ))}
        </Paper>
      )}
      <Box component="section" aria-label="Current">
        <Stack direction="row" sx={{ alignItems: 'center', mb: 1.5, minHeight: 36 }}>
          <Typography variant="h6" component="h2" sx={{ flexGrow: 1 }}>
            Current
          </Typography>
          <Button component={Link} to="/performance/pips/new" variant="contained" startIcon={<AddIcon />}>
            New PIP
          </Button>
        </Stack>
        <PipTable rows={open} loading={loading} empty="Nobody is on a performance improvement plan." />
      </Box>
      {past.length > 0 && (
        <Box component="section" aria-label="Past">
          <Typography variant="h6" component="h2" sx={{ mb: 1.5 }}>
            Past
          </Typography>
          <PipTable rows={past} loading={loading} empty="" />
        </Box>
      )}
    </Stack>
  )
}

const scorePercent = (s: Pick<PipSuggestion, 'score'>) => `${Math.floor((Number(s.score) / 5) * 100)}%`

function PipTable({ rows, loading, empty }: { rows: PipRow[]; loading: boolean; empty: string }) {
  const navigate = useNavigate()
  const today = todayIso()
  return (
    <Paper variant="outlined" sx={{ overflow: 'hidden' }}>
      <TableContainer>
        <Table>
          <TableHead>
            <TableRow>
              <TableCell>Employee</TableCell>
              <TableCell>Dates</TableCell>
              <TableCell>Status</TableCell>
              <TableCell>Next check-in</TableCell>
              <TableCell>Score</TableCell>
            </TableRow>
          </TableHead>
          <TableBody>
            {rows.map((p) => {
              const next = p.status === 'active' ? nextCheckIn(p.check_ins) : undefined
              const { score } = pipScores(p)
              return (
                <TableRow
                  key={p.id}
                  hover
                  onClick={() => navigate(`/performance/pips/${p.id}`)}
                  sx={{ cursor: 'pointer', '&:last-child td': { borderBottom: 0 } }}
                >
                  <TableCell sx={{ fontWeight: 500 }}>{p.name}</TableCell>
                  <TableCell>{formatDateRange(p.start_date, p.end_date)}</TableCell>
                  <TableCell>
                    <PipStatusChip status={p.status} />
                  </TableCell>
                  <TableCell sx={{ color: next && next.due_date < today ? 'error.main' : undefined }}>
                    {next ? `${formatDate(next.due_date)}${next.due_date < today ? ' · overdue' : ''}` : '—'}
                  </TableCell>
                  <TableCell>{score == null ? '—' : `${formatScore(score)} / 5`}</TableCell>
                </TableRow>
              )
            })}
            {!loading && !rows.length && (
              <TableRow>
                <TableCell colSpan={5} sx={{ py: 6, textAlign: 'center', color: 'text.secondary' }}>
                  {empty}
                </TableCell>
              </TableRow>
            )}
          </TableBody>
        </Table>
      </TableContainer>
    </Paper>
  )
}
