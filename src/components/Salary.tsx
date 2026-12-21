import { Chip, Paper, Table, TableBody, TableCell, TableContainer, TableHead, TableRow, Typography } from '@mui/material'
import { formatAmount } from '../lib/payroll'
import { changeOf, monthOf, phaseOf, totalOf } from '../lib/salary'
import type { MySalary } from '../lib/types'

const PHASE = {
  active: { label: 'Current', color: 'success' },
  upcoming: { label: 'Upcoming', color: 'info' },
  past: { label: 'Past', color: 'default' },
} as const

/** The salary in force now, a month. */
export function CurrentSalary({ salary }: { salary: MySalary }) {
  return (
    <Paper variant="outlined" component="section" aria-label="Current salary" sx={{ p: { xs: 2, sm: 3 } }}>
      <Typography variant="body2" sx={{ color: 'text.secondary' }}>
        Current salary, since {monthOf(salary.effective_from)}
      </Typography>
      <Typography variant="h4" sx={{ my: 0.5 }}>
        PKR {formatAmount(totalOf(salary))}
        <Typography component="span" variant="body2" sx={{ color: 'text.secondary', ml: 1 }}>
          a month
        </Typography>
      </Typography>
      <Typography variant="body2" sx={{ color: 'text.secondary' }}>
        {formatAmount(Number(salary.basic_salary))} basic + {formatAmount(Number(salary.contractual_amount))} contractual
      </Typography>
    </Paper>
  )
}

/**
 * One person's approved salaries, newest first (`rows` already sorted), each
 * with its change on the one before. `compact`, for a dialog, leaves out the
 * basic and contractual split.
 */
export function SalaryHistory({ rows, compact }: { rows: MySalary[]; compact?: boolean }) {
  return (
    <TableContainer>
      <Table aria-label="Salary history" size={compact ? 'small' : 'medium'}>
        <TableHead>
          <TableRow>
            <TableCell>From</TableCell>
            {!compact && <TableCell align="right">Basic</TableCell>}
            {!compact && <TableCell align="right">Contractual</TableCell>}
            <TableCell align="right">Total</TableCell>
            <TableCell align="right">Change</TableCell>
            <TableCell align="right" />
          </TableRow>
        </TableHead>
        <TableBody>
          {rows.map((r, i) => {
            const phase = PHASE[phaseOf(r, rows)]
            return (
              <TableRow key={r.id} sx={{ '&:last-child td': { borderBottom: 0 } }}>
                <TableCell>{monthOf(r.effective_from)}</TableCell>
                {!compact && <TableCell align="right">{formatAmount(Number(r.basic_salary))}</TableCell>}
                {!compact && <TableCell align="right">{formatAmount(Number(r.contractual_amount))}</TableCell>}
                <TableCell align="right" sx={{ fontWeight: 500 }}>
                  {formatAmount(totalOf(r))}
                </TableCell>
                <TableCell align="right">{changeOf(rows[i + 1] ?? null, r) ?? '—'}</TableCell>
                <TableCell align="right">
                  <Chip size="small" label={phase.label} color={phase.color} variant="outlined" />
                </TableCell>
              </TableRow>
            )
          })}
        </TableBody>
      </Table>
    </TableContainer>
  )
}
