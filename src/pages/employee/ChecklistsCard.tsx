import { Link } from 'react-router-dom'
import { Alert, Box, Button, Chip, Paper, Stack, Typography } from '@mui/material'
import { ONBOARDING_STATUS_COLORS, ONBOARDING_STATUS_LABELS } from '../../lib/constants'
import { canStartOffboarding, type OffboardingSummary } from '../../lib/offboarding'
import { canStartOnboarding } from '../../lib/onboarding'
import type { Employee, Onboarding } from '../../lib/types'

// The employee's onboarding (at most one) and offboardings, newest first.
export type Checklists = {
  onboarding: Pick<Onboarding, 'id' | 'status' | 'due_date'> | null
  offboardings: OffboardingSummary[]
}
export type ChecklistKind = 'onboarding' | 'offboarding'

// Where the employee's onboarding and latest offboarding stand, with a link to
// each, and a button to start one where none exists yet.
export function ChecklistsCard({
  employee,
  checklists,
  viewerId,
  error,
  onStart,
}: {
  employee: Employee
  checklists: Checklists | null
  viewerId: string | undefined
  error: string | null
  onStart: (kind: ChecklistKind) => void
}) {
  const rows = checklists
    ? [
        {
          kind: 'onboarding' as const,
          label: 'Onboarding',
          item: checklists.onboarding,
          canStart: canStartOnboarding(employee.status, checklists.onboarding),
        },
        {
          kind: 'offboarding' as const,
          label: 'Offboarding',
          item: checklists.offboardings[0] ?? null,
          canStart: canStartOffboarding(employee, checklists.offboardings, viewerId),
        },
      ]
    : []
  return (
    <Paper variant="outlined" sx={{ p: { xs: 2, sm: 3 } }}>
      <Typography variant="subtitle1" sx={{ fontWeight: 600 }}>
        Onboarding and offboarding
      </Typography>
      <Typography variant="body2" sx={{ color: 'text.secondary', mb: 2 }}>
        Their checklists under Human Resources.
      </Typography>
      <Stack spacing={1.5}>
        {rows.map((r) => (
          <Stack
            key={r.kind}
            direction="row"
            spacing={1.5}
            useFlexGap
            sx={{ alignItems: 'center', flexWrap: 'wrap' }}
          >
            <Typography variant="body2" sx={{ fontWeight: 500, minWidth: 96 }}>
              {r.label}
            </Typography>
            <Box sx={{ flexGrow: 1 }}>
              {r.item ? (
                <Chip
                  size="small"
                  label={ONBOARDING_STATUS_LABELS[r.item.status]}
                  color={ONBOARDING_STATUS_COLORS[r.item.status]}
                />
              ) : (
                <Typography variant="body2" sx={{ color: 'text.secondary' }}>
                  None
                </Typography>
              )}
            </Box>
            {r.item && (
              <Button size="small" component={Link} to={`/hr/${r.kind}/${r.item.id}`}>
                Open
              </Button>
            )}
            {r.canStart && (
              <Button size="small" variant="outlined" onClick={() => onStart(r.kind)}>
                Start {r.kind}
              </Button>
            )}
          </Stack>
        ))}
      </Stack>
      {error && (
        <Alert severity="error" sx={{ mt: 2 }}>
          {error}
        </Alert>
      )}
    </Paper>
  )
}
