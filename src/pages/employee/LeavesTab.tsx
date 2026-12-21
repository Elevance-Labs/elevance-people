import { useCallback, useState } from 'react'
import { Link } from 'react-router-dom'
import { Alert, Box, Button, MenuItem, Stack, TextField } from '@mui/material'
import { Loading } from '../../components/common'
import { BalanceCards, LeaveTable } from '../../components/Leaves'
import { supabase } from '../../lib/supabase'
import { LEAVE_WITH_TYPE, thisYear, yearBounds, yearOptions, type LeaveWithType } from '../../lib/leaves'
import type { LeaveBalance } from '../../lib/types'
import { read, useTabData, type TabProps } from './useTabData'

// An employee's balances and leaves for a year, to read. Deciding, recording
// and changing them stays on the leave requests page.
export default function LeavesTab({ employee, managerId, nameOf }: TabProps) {
  const [year, setYear] = useState(thisYear)
  const load = useCallback(async () => {
    const [from, to] = yearBounds(year)
    const [leaves, balances] = await Promise.all([
      read<LeaveWithType[]>(
        supabase
          .from('leaves')
          .select(LEAVE_WITH_TYPE)
          .eq('employee_id', employee.id)
          .gte('start_date', from)
          .lte('start_date', to)
          .order('start_date', { ascending: false }),
      ),
      read<LeaveBalance[]>(supabase.rpc('leave_balances', { p_employee_id: employee.id, p_year: year })),
    ])
    return { year, leaves, balances }
  }, [employee.id, year])
  const { data, error } = useTabData(load)

  return (
    <>
      <Stack direction="row" spacing={2} sx={{ mb: 3, alignItems: 'center' }}>
        <TextField
          select
          label="Year"
          value={year}
          onChange={(e) => setYear(Number(e.target.value))}
          sx={{ minWidth: 110 }}
        >
          {yearOptions().map((y) => (
            <MenuItem key={y} value={y}>
              {y}
            </MenuItem>
          ))}
        </TextField>
        <Box sx={{ flexGrow: 1 }} />
        <Button component={Link} to="/leaves/requests">
          Leave requests
        </Button>
      </Stack>
      {error ? (
        <Alert severity="error">{error}</Alert>
      ) : data?.year !== year ? (
        <Loading />
      ) : (
        <>
          <BalanceCards balances={data.balances} />
          <LeaveTable leaves={data.leaves} nameOf={nameOf} managerId={managerId} empty={`No leaves in ${year}.`} />
        </>
      )}
    </>
  )
}
