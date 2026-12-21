import { useCallback, useState } from 'react'
import { Link } from 'react-router-dom'
import { Alert, Box, Button, Stack, Typography } from '@mui/material'
import { useAuth } from '../../auth/AuthProvider'
import { Loading } from '../../components/common'
import { ClaimsTable, ReimbursementDialog } from '../../components/Reimbursements'
import { supabase } from '../../lib/supabase'
import { formatPkr } from '../../lib/constants'
import { PAYABLE_STATUSES } from '../../lib/payroll'
import { REIMBURSEMENT_SELECT } from '../../lib/reimbursements'
import type { Reimbursement } from '../../lib/types'
import { read, useTabData, type TabProps } from './useTabData'
import { Money } from '../../components/Money'

// Whether an employee may claim, and every claim of theirs; one opens in the
// same dialog as on the reimbursements page, with the viewer's actions.
export default function ReimbursementsTab({ employee, nameOf }: TabProps) {
  const { employee: me, isHr, isFinance } = useAuth()
  const [openId, setOpenId] = useState<string | null>(null)
  const load = useCallback(
    () =>
      read<Reimbursement[]>(
        supabase
          .from('reimbursements')
          .select(REIMBURSEMENT_SELECT)
          .eq('employee_id', employee.id)
          .order('created_at', { ascending: false }),
      ),
    [employee.id],
  )
  const { data: claims, error, reload } = useTabData(load)

  if (error) return <Alert severity="error">{error}</Alert>
  if (!claims) return <Loading />

  const openClaim = claims.find((c) => c.id === openId)
  const paid = claims.filter((c) => c.status === 'disbursed').reduce((sum, c) => sum + Number(c.amount), 0)
  // Mirrors can_claim_reimbursements(): the flag or a payroll role, while they may log in.
  const canClaim =
    PAYABLE_STATUSES.includes(employee.status) && (employee.can_claim_reimbursements || employee.app_role !== 'member')

  return (
    <>
      <Stack direction="row" spacing={2} sx={{ mb: 2, alignItems: 'center' }}>
        <Typography variant="body2" sx={{ color: 'text.secondary' }}>
          {canClaim ? 'Can claim reimbursements' : 'Can’t claim reimbursements themselves'}
          {paid > 0 && (
            <>
              {' '}
              · <Money>{formatPkr(paid)}</Money> paid out
            </>
          )}
        </Typography>
        <Box sx={{ flexGrow: 1 }} />
        <Button component={Link} to="/finance/reimbursements?tab=claimants">
          Who can claim
        </Button>
      </Stack>
      <ClaimsTable claims={claims} empty="No claims yet." onOpen={(c) => setOpenId(c.id)} />
      {openClaim && (
        <ReimbursementDialog
          claim={openClaim}
          viewer={{ id: me!.id, isHr, isFinance }}
          nameOf={nameOf}
          onChanged={() => {
            setOpenId(null)
            reload()
          }}
          onClose={() => setOpenId(null)}
        />
      )}
    </>
  )
}
