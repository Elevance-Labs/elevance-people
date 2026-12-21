import { useEffect, useState } from 'react'
import { Alert, Box, CircularProgress, Paper, Stack, Typography } from '@mui/material'
import { CurrentSalary, SalaryHistory } from '../../components/Salary'
import { supabase } from '../../lib/supabase'
import { byMonthDesc, salaryOn } from '../../lib/salary'
import type { MySalary } from '../../lib/types'

// Profile → Salary: the employee's own approved salaries (my_salaries), the
// one in force now first, then the history. Each stays until the next starts.
export default function Salary() {
  const [rows, setRows] = useState<MySalary[] | null>(null)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    supabase.rpc('my_salaries').then(({ data, error: loadError }) => {
      if (loadError) setError(loadError.message)
      else setRows(byMonthDesc((data ?? []) as MySalary[]))
    })
  }, [])

  if (error) return <Alert severity="error">{error}</Alert>
  if (!rows)
    return (
      <Box sx={{ display: 'grid', placeItems: 'center', py: 6 }}>
        <CircularProgress />
      </Box>
    )
  if (!rows.length)
    return (
      <Paper variant="outlined" sx={{ py: 8, textAlign: 'center' }}>
        <Typography sx={{ color: 'text.secondary' }}>No salary recorded yet. HR adds it through an appraisal.</Typography>
      </Paper>
    )

  const current = salaryOn(rows)
  return (
    <Stack spacing={3}>
      {current && <CurrentSalary salary={current} />}
      <Paper variant="outlined" sx={{ overflow: 'hidden' }}>
        <SalaryHistory rows={rows} />
      </Paper>
    </Stack>
  )
}
