import { useCallback } from 'react'
import { Link } from 'react-router-dom'
import {
  Alert,
  Box,
  Button,
  Chip,
  Link as MuiLink,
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
import { useAuth } from '../../auth/AuthProvider'
import { Loading } from '../../components/common'
import { CurrentSalary, SalaryHistory } from '../../components/Salary'
import { supabase } from '../../lib/supabase'
import { PAYROLL_STATUS_COLORS, PAYROLL_STATUS_LABELS, SALARY_REVISION_STATUS_LABELS } from '../../lib/constants'
import { PAYROLL_ITEM_WITH_PAYROLL, byPeriodDesc, formatAmount, periodLabel, type PayrollItemRow } from '../../lib/payroll'
import { byMonthDesc, changeOf, latestOf, monthOf, salaryOn, totalOf } from '../../lib/salary'
import type { SalaryRevision } from '../../lib/types'
import { read, useTabData, type TabProps } from './useTabData'
import { Money } from '../../components/Money'

// An employee's salary: the one in force, an appraisal still open, the
// history, and their line on each payroll. RLS hides the viewer's own
// appraisals from them, so their own record points to their profile instead.
export default function SalaryTab({ employee }: TabProps) {
  const { employee: me } = useAuth()
  const own = employee.id === me!.id
  const load = useCallback(async () => {
    const [revisions, lines] = await Promise.all([
      own ? [] : read<SalaryRevision[]>(supabase.from('salary_revisions').select('*').eq('employee_id', employee.id)),
      read<PayrollItemRow[]>(
        supabase.from('payroll_items').select(PAYROLL_ITEM_WITH_PAYROLL).eq('employee_id', employee.id),
      ),
    ])
    return { revisions, lines: lines.sort((a, b) => byPeriodDesc(a.payroll, b.payroll)) }
  }, [employee.id, own])
  const { data, error } = useTabData(load)

  if (error) return <Alert severity="error">{error}</Alert>
  if (!data) return <Loading />

  const approved = byMonthDesc(data.revisions.filter((r) => r.status === 'approved'))
  const open = data.revisions.find((r) => r.status !== 'approved')
  const current = salaryOn(approved)
  const change = open && changeOf(latestOf(approved), open)

  return (
    <Stack spacing={3}>
      {own ? (
        <Alert severity="info">
          You can’t see your own appraisals here.{' '}
          <MuiLink component={Link} to="/profile?tab=salary">
            Your salary is in your profile
          </MuiLink>
          .
        </Alert>
      ) : (
        <>
          {open && (
            <Alert
              severity="info"
              action={
                <Button color="inherit" size="small" component={Link} to={`/appraisals?status=${open.status}`}>
                  Open
                </Button>
              }
            >
              Appraisal from {monthOf(open.effective_from)}: <Money>PKR {formatAmount(totalOf(open))}</Money>
              {change && (
                <>
                  {' '}
                  (<Money>{change}</Money>)
                </>
              )}{' '}
              · {SALARY_REVISION_STATUS_LABELS[open.status]}
            </Alert>
          )}
          {current && <CurrentSalary salary={current} />}
          <Box component="section">
            <Typography variant="h6" component="h2" sx={{ mb: 1.5 }}>
              Appraisals
            </Typography>
            <Paper variant="outlined" sx={{ overflow: 'hidden' }}>
              {approved.length ? (
                <SalaryHistory rows={approved} />
              ) : (
                <Typography variant="body2" sx={{ p: 4, textAlign: 'center', color: 'text.secondary' }}>
                  No approved salary yet.
                </Typography>
              )}
            </Paper>
          </Box>
        </>
      )}

      <Box component="section">
        <Typography variant="h6" component="h2" sx={{ mb: 1.5 }}>
          Payroll
        </Typography>
        <Paper variant="outlined" sx={{ overflow: 'hidden' }}>
          <TableContainer>
            <Table aria-label="Payroll">
              <TableHead>
                <TableRow>
                  <TableCell>Month</TableCell>
                  <TableCell align="right">Gross</TableCell>
                  <TableCell align="right">Deductions</TableCell>
                  <TableCell align="right">Net</TableCell>
                  <TableCell>Payroll</TableCell>
                </TableRow>
              </TableHead>
              <TableBody>
                {data.lines.map((l) => (
                  <TableRow key={l.id} sx={{ '&:last-child td': { borderBottom: 0 } }}>
                    <TableCell>
                      <MuiLink component={Link} to={`/finance/payroll/${l.payroll.id}`}>
                        {periodLabel(l.payroll)}
                      </MuiLink>
                    </TableCell>
                    <TableCell align="right"><Money>{formatAmount(Number(l.gross_salary))}</Money></TableCell>
                    {/* Loan and tax (and an advance, on old lines): what comes off gross. */}
                    <TableCell align="right"><Money>{formatAmount(Number(l.gross_salary) - Number(l.net_salary))}</Money></TableCell>
                    <TableCell align="right" sx={{ fontWeight: 500 }}>
                      <Money>{formatAmount(Number(l.net_salary))}</Money>
                    </TableCell>
                    <TableCell>
                      <Chip
                        size="small"
                        variant="outlined"
                        label={PAYROLL_STATUS_LABELS[l.payroll.status]}
                        color={PAYROLL_STATUS_COLORS[l.payroll.status]}
                      />
                    </TableCell>
                  </TableRow>
                ))}
                {!data.lines.length && (
                  <TableRow>
                    <TableCell colSpan={5} sx={{ py: 4, textAlign: 'center', color: 'text.secondary' }}>
                      Not on any payroll yet.
                    </TableCell>
                  </TableRow>
                )}
              </TableBody>
            </Table>
          </TableContainer>
        </Paper>
      </Box>
    </Stack>
  )
}
