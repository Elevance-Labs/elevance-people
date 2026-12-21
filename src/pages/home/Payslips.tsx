import { useEffect, useState } from 'react'
import {
  Alert,
  Box,
  Button,
  CircularProgress,
  Dialog,
  DialogActions,
  DialogContent,
  DialogTitle,
  IconButton,
  Paper,
  Table,
  TableBody,
  TableCell,
  TableContainer,
  TableHead,
  TableRow,
  Typography,
} from '@mui/material'
import DownloadIcon from '@mui/icons-material/Download'
import { supabase } from '../../lib/supabase'
import { formatDay, formatEmployeeNumber } from '../../lib/constants'
import {
  MONTHS,
  downloadFile,
  formatAmount,
  payslipBreakdown,
  payslipFileName,
  periodLabel,
  type PayslipLine,
} from '../../lib/payroll'
import { payslipPdf, type PayslipCompany, type PayslipPerson } from '../../lib/payslip'
import { COMPANY_DETAIL_COLUMNS, EMPTY_COMPANY_DETAILS } from '../../lib/branding'
import { DEFAULT_PRIMARY } from '../../theme'
import type { Payslip } from '../../lib/types'
import { usePhone } from '../../components/usePhone'
import { Money } from '../../components/Money'

function Lines({ title, lines, total }: { title: string; lines: PayslipLine[]; total: PayslipLine }) {
  return (
    <Table size="small" aria-label={title} sx={{ mb: 2 }}>
      <TableHead>
        <TableRow>
          <TableCell sx={{ fontWeight: 600 }}>{title}</TableCell>
          <TableCell align="right" sx={{ fontWeight: 600 }}>
            PKR
          </TableCell>
        </TableRow>
      </TableHead>
      <TableBody>
        {lines.map(([label, amount]) => (
          <TableRow key={label}>
            <TableCell>{label}</TableCell>
            <TableCell align="right"><Money>{formatAmount(amount)}</Money></TableCell>
          </TableRow>
        ))}
        <TableRow>
          <TableCell sx={{ fontWeight: 600 }}>{total[0]}</TableCell>
          <TableCell align="right" sx={{ fontWeight: 600 }}>
            <Money>{formatAmount(total[1])}</Money>
          </TableCell>
        </TableRow>
      </TableBody>
    </Table>
  )
}

// Profile → Payslips: the signed-in person's own line of every disbursed
// payroll (my_payslips; the payroll tables themselves are HR and finance
// only). A row opens the breakdown; either downloads the PDF.
export default function Payslips({ person }: { person: PayslipPerson }) {
  const phone = usePhone()
  const [slips, setSlips] = useState<Payslip[] | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [open, setOpen] = useState<Payslip | null>(null)
  const [downloading, setDownloading] = useState<string | null>(null)

  useEffect(() => {
    supabase.rpc('my_payslips').then(({ data, error: loadError }) => {
      if (loadError) setError(loadError.message)
      setSlips((data ?? []) as Payslip[])
    })
  }, [])

  async function download(slip: Payslip) {
    setDownloading(slip.payroll_id)
    setError(null)
    try {
      // The logo and company details, read fresh. Without them the payslip
      // still goes out, with the default name and no footer.
      const { data } = await supabase
        .from('branding')
        .select(`logo_path, primary_color, ${COMPANY_DETAIL_COLUMNS}`)
        .maybeSingle()
      const company: PayslipCompany = (data as PayslipCompany | null) ?? {
        logo_path: null,
        primary_color: DEFAULT_PRIMARY,
        ...EMPTY_COMPANY_DETAILS,
      }
      downloadFile(payslipFileName(slip), await payslipPdf(slip, person, company))
    } catch {
      setError('The payslip PDF could not be made. Try again.')
    }
    setDownloading(null)
  }

  if (!slips) {
    return (
      <Box sx={{ display: 'grid', placeItems: 'center', py: 10 }}>
        <CircularProgress />
      </Box>
    )
  }

  const breakdown = open && payslipBreakdown(open)

  return (
    <>
      {error && (
        <Alert severity="error" sx={{ mb: 2 }} onClose={() => setError(null)}>
          {error}
        </Alert>
      )}
      <Paper variant="outlined" sx={{ overflow: 'hidden' }}>
        <TableContainer>
          <Table>
            <TableHead>
              <TableRow>
                <TableCell>Month</TableCell>
                <TableCell>Year</TableCell>
                <TableCell align="right">Net payable (PKR)</TableCell>
                <TableCell sx={{ width: 64 }} />
              </TableRow>
            </TableHead>
            <TableBody>
              {slips.map((s) => (
                <TableRow
                  key={s.payroll_id}
                  hover
                  onClick={() => setOpen(s)}
                  sx={{ cursor: 'pointer', '&:last-child td': { borderBottom: 0 } }}
                >
                  <TableCell sx={{ fontWeight: 500 }}>{MONTHS[s.month - 1]}</TableCell>
                  <TableCell>{s.year}</TableCell>
                  <TableCell align="right"><Money>{formatAmount(s.net_salary)}</Money></TableCell>
                  <TableCell align="right">
                    <IconButton
                      aria-label={`Download ${periodLabel(s)} payslip`}
                      disabled={downloading === s.payroll_id}
                      onClick={(e) => {
                        e.stopPropagation()
                        download(s)
                      }}
                    >
                      <DownloadIcon fontSize="small" />
                    </IconButton>
                  </TableCell>
                </TableRow>
              ))}
              {!slips.length && (
                <TableRow>
                  <TableCell colSpan={4} sx={{ py: 8, textAlign: 'center', color: 'text.secondary' }}>
                    No payslips yet. Each month’s shows here once its payroll is disbursed.
                  </TableCell>
                </TableRow>
              )}
            </TableBody>
          </Table>
        </TableContainer>
      </Paper>

      <Dialog open={!!open} onClose={() => setOpen(null)} maxWidth="sm" fullWidth fullScreen={phone}>
        <DialogTitle>Payslip · {open && periodLabel(open)}</DialogTitle>
        {open && breakdown && (
          <DialogContent>
            <Typography variant="body2" sx={{ color: 'text.secondary', mb: 2 }}>
              {open.full_name} · {formatEmployeeNumber(open.employee_number)}
              {open.disbursed_at && ` · Disbursed ${formatDay(open.disbursed_at)}`}
            </Typography>
            <Lines title="Earnings" lines={breakdown.earnings} total={['Gross salary', breakdown.gross]} />
            <Lines
              title="Deductions"
              lines={breakdown.deductions}
              total={['Total deductions', breakdown.totalDeductions]}
            />
            <Paper
              variant="outlined"
              sx={{ p: 1.5, display: 'flex', justifyContent: 'space-between', bgcolor: 'action.hover' }}
            >
              <Typography sx={{ fontWeight: 600 }}>Net payable salary</Typography>
              <Typography sx={{ fontWeight: 600 }}><Money>PKR {formatAmount(breakdown.net)}</Money></Typography>
            </Paper>
          </DialogContent>
        )}
        <DialogActions sx={{ px: 3, pb: 2 }}>
          <Button onClick={() => setOpen(null)}>Close</Button>
          <Button
            variant="contained"
            startIcon={<DownloadIcon />}
            loading={!!open && downloading === open.payroll_id}
            onClick={() => open && download(open)}
          >
            Download PDF
          </Button>
        </DialogActions>
      </Dialog>
    </>
  )
}
