import { useCallback, type ReactNode } from 'react'
import { Link } from 'react-router-dom'
import {
  Alert,
  Box,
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
import { Loading } from '../../components/common'
import { supabase } from '../../lib/supabase'
import { EQUIPMENT_STATUS_COLORS, EQUIPMENT_STATUS_LABELS, formatDate } from '../../lib/constants'
import {
  ASSIGNMENT_WITH_EQUIPMENT,
  EQUIPMENT_SELECT,
  isOpenRequest,
  type AssignmentRow,
  type EquipmentRow,
} from '../../lib/equipment'
import { read, useTabData, type TabProps } from './useTabData'

// What an employee has now, has asked for, and had before. Assigning and
// declining stay on the item's own page.
export default function EquipmentTab({ employee }: TabProps) {
  const load = useCallback(async () => {
    const [held, asked, history] = await Promise.all([
      read<EquipmentRow[]>(
        supabase.from('equipment').select(EQUIPMENT_SELECT).eq('assigned_to', employee.id).order('assigned_on'),
      ),
      read<EquipmentRow[]>(
        supabase.from('equipment').select(EQUIPMENT_SELECT).eq('requested_by', employee.id).order('request_date'),
      ),
      read<AssignmentRow[]>(
        supabase
          .from('equipment_assignments')
          .select(ASSIGNMENT_WITH_EQUIPMENT)
          .eq('employee_id', employee.id)
          .order('unassigned_on', { ascending: false }),
      ),
    ])
    return { held, requests: asked.filter(isOpenRequest), past: history.filter((h) => h.unassigned_on) }
  }, [employee.id])
  const { data, error } = useTabData(load)

  if (error) return <Alert severity="error">{error}</Alert>
  if (!data) return <Loading />

  return (
    <Stack spacing={3}>
      <Items title="Has now" columns={['Status', 'Since']} empty="Nothing assigned to them.">
        {data.held.map((e) => (
          <Item key={e.id} id={e.id} description={e.description} identifier={e.identifier}>
            <TableCell>
              <Chip
                size="small"
                variant="outlined"
                label={EQUIPMENT_STATUS_LABELS[e.status]}
                color={EQUIPMENT_STATUS_COLORS[e.status]}
              />
            </TableCell>
            <TableCell>{formatDate(e.assigned_on)}</TableCell>
          </Item>
        ))}
      </Items>
      {data.requests.length > 0 && (
        <Items title="Requested" columns={['Asked on']}>
          {data.requests.map((e) => (
            <Item key={e.id} id={e.id} description={e.description} identifier={e.identifier}>
              <TableCell>{formatDate(e.request_date)}</TableCell>
            </Item>
          ))}
        </Items>
      )}
      {data.past.length > 0 && (
        <Items title="Had before" columns={['From', 'Until']}>
          {data.past.map((h) => (
            <Item
              key={h.id}
              id={h.equipment_id}
              description={h.equipment.description}
              identifier={h.equipment.identifier}
            >
              <TableCell>{formatDate(h.assigned_on)}</TableCell>
              <TableCell>{formatDate(h.unassigned_on)}</TableCell>
            </Item>
          ))}
        </Items>
      )}
    </Stack>
  )
}

function Items({
  title,
  columns,
  empty,
  children,
}: {
  title: string
  columns: string[]
  empty?: string
  children: ReactNode[]
}) {
  return (
    <Box component="section" aria-label={title}>
      <Typography variant="h6" component="h2" sx={{ mb: 1.5 }}>
        {title}
      </Typography>
      <Paper variant="outlined" sx={{ overflow: 'hidden' }}>
        <TableContainer>
          <Table>
            <TableHead>
              <TableRow>
                <TableCell>Equipment</TableCell>
                <TableCell>Identifier</TableCell>
                {columns.map((c) => (
                  <TableCell key={c}>{c}</TableCell>
                ))}
              </TableRow>
            </TableHead>
            <TableBody>
              {children}
              {!children.length && (
                <TableRow>
                  <TableCell colSpan={2 + columns.length} sx={{ py: 4, textAlign: 'center', color: 'text.secondary' }}>
                    {empty}
                  </TableCell>
                </TableRow>
              )}
            </TableBody>
          </Table>
        </TableContainer>
      </Paper>
    </Box>
  )
}

function Item({
  id,
  description,
  identifier,
  children,
}: {
  id: string
  description: string
  identifier: string | null
  children: ReactNode
}) {
  return (
    <TableRow sx={{ '&:last-child td': { borderBottom: 0 } }}>
      <TableCell>
        <MuiLink component={Link} to={`/operations/equipment/${id}`}>
          {description}
        </MuiLink>
      </TableCell>
      <TableCell>{identifier ?? '—'}</TableCell>
      {children}
    </TableRow>
  )
}
