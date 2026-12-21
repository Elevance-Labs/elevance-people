import { useCallback, type ReactNode } from 'react'
import { Link } from 'react-router-dom'
import {
  Alert,
  Box,
  Card,
  CardActionArea,
  List,
  ListItemButton,
  ListItemText,
  Paper,
  Stack,
  Typography,
} from '@mui/material'
import { useAuth } from '../../auth/AuthProvider'
import { Loading } from '../../components/common'
import { supabase } from '../../lib/supabase'
import { SALARY_REVISION_STATUS_LABELS, formatDate, formatDateRange, formatDays, formatPkr } from '../../lib/constants'
import { EQUIPMENT_SELECT, isOpenRequest, type EquipmentRow } from '../../lib/equipment'
import { LEAVE_WITH_TYPE, remainingOf, thisYear, todayIso, type LeaveWithType } from '../../lib/leaves'
import { isOverdue } from '../../lib/onboarding'
import { PAYABLE_STATUSES } from '../../lib/payroll'
import {
  REVIEW_WITH_LINES,
  currentCycle,
  dueDateOf,
  formatScore,
  monthLabel,
  overallScore,
  type ReviewWithLines,
} from '../../lib/performance'
import { OPEN_STATUSES } from '../../lib/reimbursements'
import { monthOf, salaryOn, totalOf } from '../../lib/salary'
import type { Employee, LeaveBalance, OrgNode, Pip, Reimbursement, SalaryRevision } from '../../lib/types'
import type { Checklists } from './ChecklistsCard'
import { read, useTabData, type TabProps } from './useTabData'
import { Money } from '../../components/Money'

type Attention = { key: string; text: string; detail?: string; to: string }

const plural = (n: number, one: string, many = `${one}s`) => `${n} ${n === 1 ? one : many}`

// "2 years, 4 months" between two dates; null if the second is before the first.
function timeBetween(from: string, to: string) {
  const [y1, m1, d1] = from.split('-').map(Number)
  const [y2, m2, d2] = to.split('-').map(Number)
  const months = (y2 - y1) * 12 + m2 - m1 - (d2 < d1 ? 1 : 0)
  if (months < 0) return null
  if (!months) return 'Less than a month'
  const years = Math.floor(months / 12)
  return [years && plural(years, 'year'), months % 12 && plural(months % 12, 'month')].filter(Boolean).join(', ')
}

function timeWithCompany({ date_of_joining: joined, date_of_separation: left, status }: Employee) {
  const gone = status === 'left' || status === 'terminated'
  // Gone, but nobody recorded when.
  if (gone && !left) return 'No longer here'
  return timeBetween(joined, gone ? left! : todayIso()) ?? 'Not joined yet'
}

// An employee at a glance: what needs doing about them, then a card per area,
// each opening its tab. The page passes the onboarding and offboarding card.
export default function OverviewTab({
  employee,
  managerId,
  nameOf,
  chart,
  checklists,
  children,
}: TabProps & { chart: OrgNode[]; checklists: Checklists | null; children: ReactNode }) {
  const { employee: me } = useAuth()
  const own = employee.id === me!.id
  const load = useCallback(async () => {
    const [balances, pending, revisions, reviews, held, asked, claims, pips] = await Promise.all([
      read<LeaveBalance[]>(supabase.rpc('leave_balances', { p_employee_id: employee.id, p_year: thisYear() })),
      read<LeaveWithType[]>(
        supabase
          .from('leaves')
          .select(LEAVE_WITH_TYPE)
          .eq('employee_id', employee.id)
          .eq('status', 'pending')
          .order('start_date'),
      ),
      own ? [] : read<SalaryRevision[]>(supabase.from('salary_revisions').select('*').eq('employee_id', employee.id)),
      read<ReviewWithLines[]>(
        supabase.from('performance_reviews').select(REVIEW_WITH_LINES).eq('employee_id', employee.id),
      ),
      read<EquipmentRow[]>(supabase.from('equipment').select(EQUIPMENT_SELECT).eq('assigned_to', employee.id)),
      read<EquipmentRow[]>(supabase.from('equipment').select(EQUIPMENT_SELECT).eq('requested_by', employee.id)),
      read<Pick<Reimbursement, 'amount'>[]>(
        supabase.from('reimbursements').select('id, amount').eq('employee_id', employee.id).in('status', OPEN_STATUSES),
      ),
      read<Pick<Pip, 'id' | 'status' | 'end_date'>[]>(
        supabase.from('pips').select('id, status, end_date').eq('employee_id', employee.id).in('status', ['draft', 'active']),
      ),
    ])
    return { balances, pending, revisions, reviews, held, requests: asked.filter(isOpenRequest), claims, pip: pips[0] }
  }, [employee.id, own])
  const { data, error } = useTabData(load)

  if (error) {
    return (
      <Stack spacing={3}>
        <Alert severity="error">{error}</Alert>
        {children}
      </Stack>
    )
  }
  if (!data) return <Loading />

  const inChart = chart.some((n) => n.employee_id === employee.id)
  const reports = chart.filter((n) => n.manager_id === employee.id).length
  const limited = data.balances.flatMap((b) => {
    const left = remainingOf(b)
    return left === null ? [] : [{ name: b.name, left }]
  })
  const salary = salaryOn(data.revisions.filter((r) => r.status === 'approved'))
  const latest = data.reviews
    .filter((r) => r.status === 'submitted')
    .sort((a, b) => b.period.localeCompare(a.period))[0]

  return (
    <Stack spacing={3}>
      <NeedsAttention items={attentionFor(employee, managerId, own, data, checklists)} />
      <Box
        sx={{
          display: 'grid',
          gap: 2,
          gridTemplateColumns: { xs: 'repeat(2, minmax(0, 1fr))', sm: 'repeat(auto-fill, minmax(240px, 1fr))' },
        }}
      >
        <SummaryCard
          tab="details"
          label="Manager"
          value={managerId ? nameOf(managerId) : inChart ? 'No manager' : 'Not in the org chart'}
          detail={reports ? `Manages ${plural(reports, 'person', 'people')}` : inChart && !managerId ? 'Top of the chart' : null}
        />
        <SummaryCard
          tab="details"
          label="Time with the company"
          value={timeWithCompany(employee)}
          detail={`Joining date ${formatDate(employee.date_of_joining)}`}
        />
        <SummaryCard
          tab="leaves"
          label={`Leave left in ${thisYear()}`}
          value={limited.length ? formatDays(limited.reduce((sum, b) => sum + b.left, 0)) : '—'}
          detail={limited.map((b) => `${b.name} ${b.left}`).join(' · ')}
        />
        <SummaryCard
          tab="salary"
          label="Current salary"
          value={own ? 'In your profile' : salary ? <Money>{formatPkr(totalOf(salary))}</Money> : '—'}
          detail={own ? null : salary ? `A month, since ${monthOf(salary.effective_from)}` : 'No approved salary'}
        />
        <SummaryCard
          tab="performance"
          label="Latest review"
          value={latest ? `${formatScore(overallScore(latest.kpis))} / 5` : '—'}
          detail={latest ? monthLabel(latest.period) : 'No submitted reviews'}
        />
        <SummaryCard
          tab="equipment"
          label="Equipment"
          value={plural(data.held.length, 'item')}
          detail={[
            data.held.map((e) => e.description).join(', '),
            data.requests.length && `${data.requests.length} requested`,
          ]
            .filter(Boolean)
            .join(' · ')}
        />
        <SummaryCard
          tab="reimbursements"
          label="Open claims"
          value={data.claims.length}
          detail={
            data.claims.length ? (
              <>
                <Money>{formatPkr(data.claims.reduce((s, c) => s + Number(c.amount), 0))}</Money> in all
              </>
            ) : null
          }
        />
      </Box>
      {children}
    </Stack>
  )
}

function attentionFor(
  employee: Employee,
  managerId: string | null,
  own: boolean,
  data: { pending: LeaveWithType[]; revisions: SalaryRevision[]; reviews: ReviewWithLines[]; pip?: Pick<Pip, 'id' | 'status' | 'end_date'> },
  checklists: Checklists | null,
): Attention[] {
  const items: Attention[] = data.pending.map((l) => ({
    key: l.id,
    text: 'Leave waiting for approval',
    detail: `${l.leave_type?.name}, ${formatDateRange(l.start_date, l.end_date)} (${formatDays(l.days)})`,
    to: '/leaves/requests',
  }))

  const appraisal = data.revisions.find((r) => r.status !== 'approved')
  if (appraisal)
    items.push({
      key: appraisal.id,
      text: `Appraisal ${SALARY_REVISION_STATUS_LABELS[appraisal.status].toLowerCase()}`,
      detail: `From ${monthOf(appraisal.effective_from)}`,
      to: `/appraisals?status=${appraisal.status}`,
    })

  // Reviews past their due date: drafts of any month, and last month's if not
  // started (as performance_due: someone who may log in and had joined by its
  // 1st; only a manager can write one). Your own drafts are hidden from you.
  if (!own) {
    const today = todayIso()
    for (const r of data.reviews.filter((x) => x.status === 'draft' && today > x.due_date))
      items.push({
        key: r.id,
        text: `${monthLabel(r.period)} review is overdue`,
        detail: `Still a draft, due ${formatDate(r.due_date)}`,
        to: `/performance/reviews/${r.id}`,
      })
    const period = currentCycle()
    if (
      managerId &&
      PAYABLE_STATUSES.includes(employee.status) &&
      employee.date_of_joining <= period &&
      today > dueDateOf(period) &&
      !data.reviews.some((r) => r.period === period)
    )
      items.push({
        key: 'review',
        text: `${monthLabel(period)} review is overdue`,
        detail: `Not started, due ${formatDate(dueDateOf(period))}`,
        to: '/performance?tab=people',
      })
  }

  if (data.pip)
    items.push({
      key: data.pip.id,
      text: data.pip.status === 'draft' ? 'Performance improvement plan not started' : 'On a performance improvement plan',
      detail: data.pip.status === 'draft' ? 'Still a draft' : `Until ${formatDate(data.pip.end_date)}`,
      to: `/performance/pips/${data.pip.id}`,
    })

  const onboarding = checklists?.onboarding
  if (onboarding?.status === 'in_progress')
    items.push({
      key: onboarding.id,
      text: isOverdue(onboarding) ? 'Onboarding is overdue' : 'Onboarding in progress',
      detail: `Due ${formatDate(onboarding.due_date)}`,
      to: `/hr/onboarding/${onboarding.id}`,
    })
  const offboarding = checklists?.offboardings.find((o) => o.status === 'in_progress')
  if (offboarding)
    items.push({ key: offboarding.id, text: 'Offboarding in progress', to: `/hr/offboarding/${offboarding.id}` })
  return items
}

function NeedsAttention({ items }: { items: Attention[] }) {
  return (
    <Paper variant="outlined" component="section" aria-label="Needs attention" sx={{ overflow: 'hidden' }}>
      <Typography variant="subtitle1" component="h2" sx={{ fontWeight: 600, px: 2, pt: 2, pb: items.length ? 0.5 : 0 }}>
        Needs attention
      </Typography>
      {items.length ? (
        <List disablePadding>
          {items.map((item, i) => (
            <ListItemButton key={item.key} component={Link} to={item.to} divider={i < items.length - 1}>
              <ListItemText primary={item.text} secondary={item.detail} />
            </ListItemButton>
          ))}
        </List>
      ) : (
        <Typography variant="body2" sx={{ px: 2, pb: 2, color: 'text.secondary' }}>
          Nothing right now.
        </Typography>
      )}
    </Paper>
  )
}

function SummaryCard({
  tab,
  label,
  value,
  detail,
}: {
  tab: string
  label: string
  value: ReactNode
  detail: ReactNode
}) {
  return (
    <Card variant="outlined" aria-label={label}>
      <CardActionArea component={Link} to={`?tab=${tab}`} replace sx={{ p: 2, height: '100%' }}>
        <Typography variant="body2" sx={{ color: 'text.secondary' }}>
          {label}
        </Typography>
        <Typography variant="h6" component="p" sx={{ my: 0.5 }}>
          {value}
        </Typography>
        {detail && (
          <Typography variant="body2" sx={{ color: 'text.secondary', overflowWrap: 'anywhere' }}>
            {detail}
          </Typography>
        )}
      </CardActionArea>
    </Card>
  )
}
