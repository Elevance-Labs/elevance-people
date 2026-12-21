import { useEffect, useMemo, useState } from 'react'
import { useNavigate, useSearchParams } from 'react-router-dom'
import {
  Alert,
  Autocomplete,
  Box,
  Button,
  Chip,
  IconButton,
  MenuItem,
  Stack,
  TextField,
  Typography,
} from '@mui/material'
import AddIcon from '@mui/icons-material/Add'
import DeleteOutlineIcon from '@mui/icons-material/DeleteOutlined'
import { useAuth } from '../../auth/AuthProvider'
import { supabase } from '../../lib/supabase'
import { formatDate } from '../../lib/constants'
import { todayIso } from '../../lib/leaves'
import {
  CHECK_IN_LABELS,
  MAX_AREAS,
  PIP_STATUSES,
  addDays,
  areaIdeas,
  checkInDates,
  pipDraftProblems,
  pipError,
  type PipDraft,
  type PipWithParts,
} from '../../lib/pips'
import { REVIEW_WITH_LINES, type ReviewWithLines } from '../../lib/performance'
import type { DirectoryEntry, Pip } from '../../lib/types'
import { ConfirmDialog, PageHeader } from '../../components/common'
import { Block } from '../../components/ReviewLines'

type Person = Pick<DirectoryEntry, 'id' | 'full_name' | 'designation' | 'status'>

const blank = (employeeId: string): PipDraft => ({
  employee_id: employeeId,
  reason: '',
  start_date: todayIso(),
  end_date: addDays(todayIso(), 30),
  check_in_weeks: 1,
  areas: [{ title: '', target: '' }],
})

const fromPip = (p: PipWithParts): PipDraft => ({
  employee_id: p.employee_id,
  reason: p.reason,
  start_date: p.start_date,
  end_date: p.end_date,
  check_in_weeks: p.check_in_weeks,
  areas: p.areas.map(({ title, target }) => ({ title, target })),
})

/**
 * HR writing a plan: a new one (for ?employee=, if given) or a draft. Nobody
 * but HR sees it until it starts; after that it can't be changed.
 */
export default function PipForm({ pip, onStarted }: { pip?: PipWithParts; onStarted?: () => void }) {
  const { employee } = useAuth()
  const me = employee!.id
  const navigate = useNavigate()
  const [params] = useSearchParams()
  const [form, setForm] = useState<PipDraft>(() => (pip ? fromPip(pip) : blank(params.get('employee') ?? '')))
  // Set once saved, so that a retry changes that draft instead of adding one.
  const [savedId, setSavedId] = useState<string | null>(pip?.id ?? null)
  const [people, setPeople] = useState<Person[]>([])
  const [reviews, setReviews] = useState<ReviewWithLines[]>([])
  const [problems, setProblems] = useState<string[]>([])
  const [error, setError] = useState<string | null>(null)
  const [notice, setNotice] = useState<string | null>(null)
  const [busy, setBusy] = useState<'save' | 'start' | 'delete' | null>(null)
  const [confirm, setConfirm] = useState<'start' | 'delete' | null>(null)

  useEffect(() => {
    supabase
      .from('employee_directory')
      .select('id, full_name, designation, status')
      .order('full_name')
      .then(({ data, error: loadError }) => {
        if (loadError) setError(loadError.message)
        else setPeople(data as Person[])
      })
  }, [])

  // Their reviews, for ideas of what to work on.
  useEffect(() => {
    setReviews([])
    if (!form.employee_id) return
    let current = true
    supabase
      .from('performance_reviews')
      .select(REVIEW_WITH_LINES)
      .eq('employee_id', form.employee_id)
      .eq('status', 'submitted')
      .then(({ data }) => current && setReviews((data ?? []) as unknown as ReviewWithLines[]))
    return () => {
      current = false
    }
  }, [form.employee_id])

  const offered = people.filter((p) => p.id !== me && PIP_STATUSES.includes(p.status))
  const person = people.find((p) => p.id === form.employee_id) ?? null
  const name = person?.full_name ?? 'the employee'
  const ideas = useMemo(
    () => areaIdeas(reviews).filter((idea) => !form.areas.some((a) => a.title.trim() === idea)),
    [reviews, form.areas],
  )
  const dates =
    form.start_date && form.end_date ? checkInDates(form.start_date, form.end_date, form.check_in_weeks) : []

  const set = (change: Partial<PipDraft>) => setForm((f) => ({ ...f, ...change }))
  const setArea = (i: number, change: Partial<PipDraft['areas'][number]>) =>
    set({ areas: form.areas.map((a, j) => (j === i ? { ...a, ...change } : a)) })

  // An idea fills the first unnamed area, or adds one.
  function takeIdea(title: string) {
    const empty = form.areas.findIndex((a) => !a.title.trim())
    if (empty >= 0) setArea(empty, { title })
    else set({ areas: [...form.areas, { title, target: '' }] })
  }

  function check(starting: boolean) {
    setError(null)
    setNotice(null)
    const found = pipDraftProblems(form, starting)
    setProblems(found)
    return !found.length
  }

  async function save() {
    const { data, error: saveError } = await supabase.rpc('pip_save', {
      p_pip_id: savedId,
      p_employee_id: form.employee_id,
      p_reason: form.reason.trim(),
      p_start_date: form.start_date,
      p_end_date: form.end_date,
      p_check_in_weeks: form.check_in_weeks,
      p_areas: form.areas.map((a) => ({ title: a.title.trim(), target: a.target.trim() })),
    })
    if (saveError) {
      setError(pipError(saveError))
      return null
    }
    setSavedId(data as string)
    return data as string
  }

  async function saveDraft() {
    if (!check(false)) return
    setBusy('save')
    const id = await save()
    setBusy(null)
    if (!id) return
    if (pip) setNotice('Draft saved.')
    else navigate(`/performance/pips/${id}`, { replace: true })
  }

  async function start() {
    setConfirm(null)
    setBusy('start')
    const id = await save()
    if (id) {
      const { error: startError } = await supabase.rpc('pip_start', { p_pip_id: id })
      if (startError) setError(pipError(startError))
      else if (onStarted) onStarted()
      else navigate(`/performance/pips/${id}`, { replace: true })
    }
    setBusy(null)
  }

  async function remove() {
    setConfirm(null)
    setBusy('delete')
    const { error: deleteError } = await supabase.from('pips').delete().eq('id', pip!.id)
    setBusy(null)
    if (deleteError) return setError(pipError(deleteError))
    navigate('/performance?tab=pips')
  }

  return (
    <>
      <PageHeader
        title={pip ? `${person?.full_name ?? 'Employee'}'s plan` : 'New performance improvement plan'}
        subtitle="Only HR sees a draft. The employee and their manager see it once it starts."
        back="/performance?tab=pips"
        actions={
          pip && (
            <Button color="error" onClick={() => setConfirm('delete')} loading={busy === 'delete'} disabled={!!busy}>
              Delete draft
            </Button>
          )
        }
      />
      <Stack spacing={3}>
        <Block title="Why">
          <Stack spacing={2.5}>
            {pip ? null : (
              <Autocomplete
                options={offered}
                value={person}
                onChange={(_e, p) => set({ employee_id: p?.id ?? '' })}
                getOptionLabel={(p) => p.full_name}
                isOptionEqualToValue={(a, b) => a.id === b.id}
                renderInput={(field) => <TextField {...field} label="Employee" required />}
              />
            )}
            <TextField
              label="Reason"
              required
              fullWidth
              multiline
              minRows={3}
              helperText="Why this plan is needed. The employee reads it."
              value={form.reason}
              onChange={(e) => set({ reason: e.target.value })}
              slotProps={{ htmlInput: { maxLength: 5000 } }}
            />
          </Stack>
        </Block>

        <Block
          title="Areas for improvement"
          subtitle="Up to 5. Each one is rated against its target at every check-in, so make targets something you can check."
        >
          {ideas.length > 0 && (
            <Box role="group" aria-label="From their last two reviews">
              <Typography variant="body2" sx={{ color: 'text.secondary', mb: 1 }}>
                Rated low or not met in their last two reviews:
              </Typography>
              <Stack direction="row" spacing={1} sx={{ flexWrap: 'wrap', rowGap: 1 }}>
                {ideas.map((idea) => (
                  <Chip
                    key={idea}
                    label={idea}
                    icon={<AddIcon />}
                    variant="outlined"
                    onClick={() => takeIdea(idea)}
                    disabled={form.areas.length >= MAX_AREAS && form.areas.every((a) => a.title.trim())}
                  />
                ))}
              </Stack>
            </Box>
          )}
          {form.areas.map((a, i) => (
            <Stack key={i} spacing={2} component="section" aria-label={`Area ${i + 1}`}>
              <Stack direction="row" spacing={1} sx={{ alignItems: 'center' }}>
                <TextField
                  label="Area"
                  required
                  fullWidth
                  placeholder="e.g. Missing deadlines"
                  value={a.title}
                  onChange={(e) => setArea(i, { title: e.target.value })}
                  slotProps={{ htmlInput: { maxLength: 200 } }}
                />
                {form.areas.length > 1 && (
                  <IconButton
                    aria-label={`Remove area ${i + 1}`}
                    onClick={() => set({ areas: form.areas.filter((_, j) => j !== i) })}
                  >
                    <DeleteOutlineIcon />
                  </IconButton>
                )}
              </Stack>
              <TextField
                label="Target"
                required
                fullWidth
                multiline
                placeholder="e.g. At least 90% of tasks delivered by the agreed date"
                helperText="What must be true by the end date"
                value={a.target}
                onChange={(e) => setArea(i, { target: e.target.value })}
                slotProps={{ htmlInput: { maxLength: 1000 } }}
              />
            </Stack>
          ))}
          {form.areas.length < MAX_AREAS && (
            <Box>
              <Button startIcon={<AddIcon />} onClick={() => set({ areas: [...form.areas, { title: '', target: '' }] })}>
                Add area
              </Button>
            </Box>
          )}
        </Block>

        <Block title="Dates and check-ins">
          <Stack spacing={2}>
            <Stack direction={{ xs: 'column', sm: 'row' }} spacing={2}>
              <TextField
                type="date"
                label="Start date"
                required
                value={form.start_date}
                onChange={(e) => set({ start_date: e.target.value })}
                slotProps={{ inputLabel: { shrink: true } }}
              />
              <TextField
                type="date"
                label="End date"
                required
                value={form.end_date}
                onChange={(e) => set({ end_date: e.target.value })}
                slotProps={{ inputLabel: { shrink: true } }}
              />
              <TextField
                select
                label="Check-ins"
                value={form.check_in_weeks}
                onChange={(e) => set({ check_in_weeks: Number(e.target.value) as Pip['check_in_weeks'] })}
                sx={{ minWidth: 200 }}
              >
                {([1, 2] as const).map((w) => (
                  <MenuItem key={w} value={w}>
                    {CHECK_IN_LABELS[w]}
                  </MenuItem>
                ))}
              </TextField>
            </Stack>
            {dates.length > 0 && dates.length <= 60 && (
              <Typography variant="body2" sx={{ color: 'text.secondary' }}>
                {dates.length === 1 ? '1 check-in' : `${dates.length} check-ins`}, filled in by their manager or HR:{' '}
                {dates.map((d) => formatDate(d)).join(' · ')}
              </Typography>
            )}
          </Stack>
        </Block>

        {problems.length > 0 && (
          <Alert severity="warning">
            Before going on:
            <Box component="ul" sx={{ m: 0, pl: 2.5 }}>
              {problems.map((p) => (
                <li key={p}>{p}</li>
              ))}
            </Box>
          </Alert>
        )}
        {error && (
          <Alert severity="error" onClose={() => setError(null)}>
            {error}
          </Alert>
        )}
        {notice && <Alert severity="success">{notice}</Alert>}
        <Stack direction="row" spacing={1.5} sx={{ justifyContent: 'flex-end' }}>
          <Button onClick={saveDraft} loading={busy === 'save'} disabled={!!busy}>
            Save draft
          </Button>
          <Button
            variant="contained"
            onClick={() => check(true) && setConfirm('start')}
            loading={busy === 'start'}
            disabled={!!busy}
          >
            Start plan
          </Button>
        </Stack>
      </Stack>

      <ConfirmDialog
        open={confirm === 'start'}
        title="Start this plan?"
        message={`${name} sees it on their dashboard straight away, and so does their manager. The reason, areas and targets can't be changed after this. The app sends no email, so talk to them first.`}
        confirmLabel="Start"
        onConfirm={start}
        onClose={() => setConfirm(null)}
      />
      <ConfirmDialog
        open={confirm === 'delete'}
        title="Delete this draft?"
        message="It goes for good. Nobody but HR has seen it."
        confirmLabel="Delete"
        destructive
        onConfirm={remove}
        onClose={() => setConfirm(null)}
      />
    </>
  )
}
