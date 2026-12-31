import { Suspense, useEffect, useState, type ReactElement } from 'react'
import { Link, Outlet, useLocation } from 'react-router-dom'
import {
  AppBar,
  Box,
  ButtonBase,
  Divider,
  Drawer,
  IconButton,
  List,
  ListItemButton,
  ListItemIcon,
  ListItemText,
  ListSubheader,
  Menu,
  MenuItem,
  TextField,
  Toolbar,
  Tooltip,
  Typography,
  useMediaQuery,
  useTheme,
} from '@mui/material'
import AccountTreeOutlinedIcon from '@mui/icons-material/AccountTreeOutlined'
import ApartmentOutlinedIcon from '@mui/icons-material/ApartmentOutlined'
import BadgeOutlinedIcon from '@mui/icons-material/BadgeOutlined'
import BeachAccessOutlinedIcon from '@mui/icons-material/BeachAccessOutlined'
import CampaignOutlinedIcon from '@mui/icons-material/CampaignOutlined'
import CelebrationOutlinedIcon from '@mui/icons-material/CelebrationOutlined'
import ChecklistOutlinedIcon from '@mui/icons-material/ChecklistOutlined'
import DashboardOutlinedIcon from '@mui/icons-material/DashboardOutlined'
import DescriptionOutlinedIcon from '@mui/icons-material/DescriptionOutlined'
import DevicesOutlinedIcon from '@mui/icons-material/DevicesOutlined'
import EventAvailableOutlinedIcon from '@mui/icons-material/EventAvailableOutlined'
import EventNoteOutlinedIcon from '@mui/icons-material/EventNoteOutlined'
import InsightsOutlinedIcon from '@mui/icons-material/InsightsOutlined'
import ExpandMoreIcon from '@mui/icons-material/ExpandMore'
import KeyOutlinedIcon from '@mui/icons-material/KeyOutlined'
import HowToRegOutlinedIcon from '@mui/icons-material/HowToRegOutlined'
import PersonRemoveOutlinedIcon from '@mui/icons-material/PersonRemoveOutlined'
import PlaylistRemoveOutlinedIcon from '@mui/icons-material/PlaylistRemoveOutlined'
import ReceiptLongOutlinedIcon from '@mui/icons-material/ReceiptLongOutlined'
import RequestQuoteOutlinedIcon from '@mui/icons-material/RequestQuoteOutlined'
import LightbulbOutlinedIcon from '@mui/icons-material/LightbulbOutlined'
import LogoutIcon from '@mui/icons-material/Logout'
import MenuBookOutlinedIcon from '@mui/icons-material/MenuBookOutlined'
import MenuIcon from '@mui/icons-material/Menu'
import KeyboardDoubleArrowLeftIcon from '@mui/icons-material/KeyboardDoubleArrowLeft'
import KeyboardDoubleArrowRightIcon from '@mui/icons-material/KeyboardDoubleArrowRight'
import PaymentsOutlinedIcon from '@mui/icons-material/PaymentsOutlined'
import PriceCheckOutlinedIcon from '@mui/icons-material/PriceCheckOutlined'
import PaletteOutlinedIcon from '@mui/icons-material/PaletteOutlined'
import PeopleOutlineIcon from '@mui/icons-material/PeopleOutlined'
import PersonOutlineIcon from '@mui/icons-material/PersonOutlined'
import StorefrontOutlinedIcon from '@mui/icons-material/StorefrontOutlined'
import TaskAltOutlinedIcon from '@mui/icons-material/TaskAltOutlined'
import TrendingUpOutlinedIcon from '@mui/icons-material/TrendingUpOutlined'
import ViewKanbanOutlinedIcon from '@mui/icons-material/ViewKanbanOutlined'
import WorkOutlineIcon from '@mui/icons-material/WorkOutlined'
import { useAuth } from '../auth/AuthProvider'
import { APP_ROLE_LABELS } from '../lib/constants'
import { titleOf } from '../lib/people'
import { PASSWORD_MIN_LENGTH } from '../lib/passwordLogin'
import { supabase } from '../lib/supabase'
import AppSwitcher from './AppSwitcher'
import { useNavCollapsed } from './useNavCollapsed'
import { FormDialog, Loading, Logo, PersonAvatar } from './common'
import { InstallBanner, InstallNavButton } from './InstallApp'
import { MoneyToggle } from './Money'
import ThemeModeSwitch from './ThemeModeSwitch'

const DRAWER_WIDTH = 248
// Collapsed, the navigation is a rail just wide enough for its icons.
const RAIL_WIDTH = 68
/**
 * The header's left padding on a wide screen, so the app switcher's icon (a
 * 40px button) sits over the navigation's icons: the rail's centre (less its
 * 1px border), or the open list's icon (12px list + 16px item padding + 12).
 */
const headerStart = (rail: boolean) => `${(rail ? (RAIL_WIDTH - 1) / 2 : 12 + 16 + 12) - 20}px`

interface NavItem {
  to: string
  label: string
  icon: ReactElement
  hrOnly?: boolean
  // HR, or anyone with direct reports in the org chart.
  approversOnly?: boolean
  // HR, or anyone on a job's hiring team (manager or interviewer).
  hiringTeamOnly?: boolean
  companyAdminOnly?: boolean
  // HR, finance admins and company admins.
  payrollOnly?: boolean
  // HR, finance admins and company admins.
  operationsOnly?: boolean
  // Whoever HR allows to claim reimbursements.
  claimantsOnly?: boolean
}

// A section shows when the person may see at least one of its items.
interface NavSection {
  title: string
  items: NavItem[]
}

const NAV: NavSection[] = [
  {
    title: 'Home',
    items: [
      { to: '/dashboard', label: 'Dashboard', icon: <DashboardOutlinedIcon /> },
      { to: '/handbook', label: 'Handbook', icon: <MenuBookOutlinedIcon /> },
      { to: '/resources', label: 'Resources', icon: <LightbulbOutlinedIcon /> },
      { to: '/profile', label: 'Profile', icon: <PersonOutlineIcon /> },
      { to: '/leaves', label: 'My leaves', icon: <BeachAccessOutlinedIcon /> },
      { to: '/reimbursements', label: 'My reimbursements', icon: <ReceiptLongOutlinedIcon />, claimantsOnly: true },
    ],
  },
  {
    title: 'People',
    items: [
      { to: '/employees', label: 'Employees', icon: <PeopleOutlineIcon />, hrOnly: true },
      { to: '/org-chart', label: 'Org chart', icon: <AccountTreeOutlinedIcon /> },
      { to: '/performance', label: 'Performance', icon: <TrendingUpOutlinedIcon /> },
      { to: '/appraisals', label: 'Appraisals', icon: <RequestQuoteOutlinedIcon />, hrOnly: true },
    ],
  },
  {
    title: 'Leaves',
    items: [
      { to: '/leaves/requests', label: 'Leave requests', icon: <EventAvailableOutlinedIcon />, approversOnly: true },
    ],
  },
  {
    title: 'Hiring',
    items: [
      { to: '/jobs', label: 'Job openings', icon: <WorkOutlineIcon />, hrOnly: true },
      { to: '/applications', label: 'Applications', icon: <ViewKanbanOutlinedIcon />, hiringTeamOnly: true },
    ],
  },
  {
    title: 'Human Resources',
    items: [
      // Managers tick their department's tasks on their direct reports' onboardings,
      // and sign off their offboardings.
      { to: '/hr/onboarding', label: 'Onboarding', icon: <HowToRegOutlinedIcon />, approversOnly: true },
      { to: '/hr/offboarding', label: 'Offboarding', icon: <PersonRemoveOutlinedIcon />, approversOnly: true },
    ],
  },
  {
    title: 'Finance',
    items: [
      { to: '/finance/payroll', label: 'Payroll', icon: <PaymentsOutlinedIcon />, payrollOnly: true },
      { to: '/finance/reimbursements', label: 'Reimbursements', icon: <PriceCheckOutlinedIcon />, payrollOnly: true },
    ],
  },
  {
    title: 'Operations',
    items: [
      { to: '/operations/equipment', label: 'Equipment', icon: <DevicesOutlinedIcon />, operationsOnly: true },
    ],
  },
  {
    title: 'Company',
    items: [
      { to: '/company/departments', label: 'Departments', icon: <ApartmentOutlinedIcon />, companyAdminOnly: true },
      { to: '/company/designations', label: 'Designations', icon: <BadgeOutlinedIcon />, companyAdminOnly: true },
      // HR sets up KPIs, expectations, leave, holidays and announcements too, so these are open to HR admins.
      { to: '/company/kpis', label: 'KPIs', icon: <InsightsOutlinedIcon />, hrOnly: true },
      { to: '/company/expectations', label: 'Expectations', icon: <TaskAltOutlinedIcon />, hrOnly: true },
      { to: '/company/leaves', label: 'Leaves', icon: <EventNoteOutlinedIcon />, hrOnly: true },
      { to: '/company/holidays', label: 'Holidays', icon: <CelebrationOutlinedIcon />, hrOnly: true },
      { to: '/company/announcements', label: 'Announcements', icon: <CampaignOutlinedIcon />, hrOnly: true },
      { to: '/company/branding', label: 'Branding', icon: <PaletteOutlinedIcon />, companyAdminOnly: true },
    ],
  },
  {
    title: 'Configuration',
    items: [
      { to: '/configuration/onboarding', label: 'Onboarding', icon: <ChecklistOutlinedIcon />, companyAdminOnly: true },
      { to: '/configuration/offboarding', label: 'Offboarding', icon: <PlaylistRemoveOutlinedIcon />, companyAdminOnly: true },
      { to: '/configuration/vendors', label: 'Vendors', icon: <StorefrontOutlinedIcon />, operationsOnly: true },
      { to: '/configuration/guides', label: 'Guides', icon: <DescriptionOutlinedIcon />, companyAdminOnly: true },
    ],
  },
]

export default function Layout() {
  const {
    employee,
    isHr,
    isCompanyAdmin,
    isManager,
    isHiringTeam,
    canManagePayroll,
    canManageOperations,
    canClaimReimbursements,
    recovering,
    endRecovery,
    signOut,
  } = useAuth()
  const theme = useTheme()
  const desktop = useMediaQuery(theme.breakpoints.up('md'))
  const { pathname } = useLocation()
  const [mobileOpen, setMobileOpen] = useState(false)
  // On a wide screen the navigation folds to a rail of icons; the choice is
  // remembered, and shared with the other Elevance apps.
  const [collapsed, toggleCollapsed] = useNavCollapsed()
  const rail = desktop && collapsed
  const navWidth = rail ? RAIL_WIDTH : DRAWER_WIDTH
  const navLabel = rail ? 'Expand navigation' : 'Collapse navigation'
  const [userMenu, setUserMenu] = useState<HTMLElement | null>(null)
  const [changingPassword, setChangingPassword] = useState(false)
  const [designation, setDesignation] = useState<string | null>(null)
  const designationId = employee?.designation_id

  useEffect(() => {
    if (!designationId) return setDesignation(null)
    supabase
      .from('designations')
      .select('title')
      .eq('id', designationId)
      .maybeSingle()
      .then(({ data }) => setDesignation(data?.title ?? null))
  }, [designationId])

  if (!employee) return null

  // The most specific item wins, so /leaves/requests doesn't also light up /leaves.
  const activeTo = NAV.flatMap((section) => section.items)
    .map((item) => item.to)
    .filter((to) => pathname === to || pathname.startsWith(`${to}/`))
    .sort((a, b) => b.length - a.length)[0]

  const drawer = (
    <>
      <Toolbar />
      {/* On a phone the offer to install leads the navigation, until dismissed. */}
      {!desktop && <InstallBanner />}
      {NAV.map((section) => {
        const items = section.items.filter(
          (item) =>
            (isHr || !item.hrOnly) &&
            (isHr || isManager || !item.approversOnly) &&
            (isHr || isHiringTeam || !item.hiringTeamOnly) &&
            (isCompanyAdmin || !item.companyAdminOnly) &&
            (canManagePayroll || !item.payrollOnly) &&
            (canManageOperations || !item.operationsOnly) &&
            (canClaimReimbursements || !item.claimantsOnly),
        )
        if (!items.length) return null
        return (
          <List
            key={section.title}
            sx={{ px: rail ? 1 : 1.5 }}
            aria-label={section.title}
            subheader={
              rail ? (
                <Box sx={{ height: 12 }} />
              ) : (
                <ListSubheader disableSticky sx={{ bgcolor: 'transparent', lineHeight: '36px' }}>
                  {section.title}
                </ListSubheader>
              )
            }
          >
            {items.map((item) => (
              <Tooltip key={item.to} title={rail ? item.label : ''} placement="right">
              <ListItemButton
                component={Link}
                to={item.to}
                selected={item.to === activeTo}
                aria-label={item.label}
                onClick={() => setMobileOpen(false)}
                sx={{
                  borderRadius: 2,
                  mb: 0.5,
                  justifyContent: rail ? 'center' : 'flex-start',
                  '&.Mui-selected': {
                    color: 'primary.main',
                    '& .MuiListItemIcon-root': { color: 'primary.main' },
                  },
                }}
              >
                <ListItemIcon sx={{ minWidth: rail ? 0 : 40 }}>{item.icon}</ListItemIcon>
                {!rail && <ListItemText primary={item.label} slotProps={{ primary: { sx: { fontWeight: 500 } } }} />}
              </ListItemButton>
              </Tooltip>
            ))}
          </List>
        )
      })}
      {/* Pinned to the foot of the navigation, where it stays put whether the
          navigation is folded or not. Not a page, so not a list item. Install
          shares the row, after Collapse; on the rail it sits above it. */}
      {desktop && (
        <Box
          sx={{
            mt: 'auto', position: 'sticky', bottom: 0, p: 1, bgcolor: 'background.paper', borderTop: 1, borderColor: 'divider',
            display: 'flex', flexDirection: rail ? 'column' : 'row', gap: 0.5,
          }}
        >
          {rail && <InstallNavButton rail />}
          <Tooltip title={rail ? navLabel : ''} placement="right">
            <ButtonBase
              onClick={toggleCollapsed}
              aria-label={navLabel}
              aria-expanded={!rail}
              sx={{
                flex: rail ? 'none' : 1, minWidth: 0, borderRadius: 2, py: 1, px: rail ? 0 : 1.25, gap: 1.5, color: 'text.secondary',
                justifyContent: rail ? 'center' : 'flex-start', '&:hover': { bgcolor: 'action.hover' },
              }}
            >
              {rail ? <KeyboardDoubleArrowRightIcon /> : <KeyboardDoubleArrowLeftIcon />}
              {!rail && <Typography variant="body2" noWrap sx={{ fontWeight: 500 }}>Collapse</Typography>}
            </ButtonBase>
          </Tooltip>
          {!rail && <InstallNavButton rail={false} />}
        </Box>
      )}
    </>
  )

  return (
    <Box sx={{ display: 'flex', minHeight: '100vh' }}>
      <AppBar
        position="fixed"
        color="inherit"
        elevation={0}
        sx={{ zIndex: theme.zIndex.drawer + 1, borderBottom: 1, borderColor: 'divider' }}
      >
        <Toolbar sx={{ gap: { xs: 0.75, sm: 1.5 }, ...(desktop && { pl: { xs: headerStart(rail) } }) }}>
          {!desktop && (
            <IconButton edge="start" aria-label="Open navigation" onClick={() => setMobileOpen(true)}>
              <MenuIcon />
            </IconButton>
          )}
          <AppSwitcher current="people" email={employee.company_email} />
          <Logo />
          <Typography variant="h6" component="div" noWrap sx={{ display: { xs: 'none', sm: 'block' } }}>
            Elevance People
          </Typography>
          <Box sx={{ flexGrow: 1 }} />

          <MoneyToggle />
          <ButtonBase
            onClick={(e) => setUserMenu(e.currentTarget)}
            aria-label="Account menu"
            sx={{ borderRadius: 6, py: 0.5, pl: 0.5, pr: 1, gap: 1.25, flexShrink: 0, '&:hover': { bgcolor: 'action.hover' } }}
          >
            <PersonAvatar name={employee.full_name} size={34} />
            <Box sx={{ textAlign: 'left', display: { xs: 'none', md: 'block' } }}>
              <Typography variant="body2" sx={{ fontWeight: 500, lineHeight: 1.2 }}>
                {employee.full_name}
              </Typography>
              <Typography variant="caption" sx={{ color: 'text.secondary' }}>
                {APP_ROLE_LABELS[employee.app_role]}
              </Typography>
            </Box>
            <ExpandMoreIcon fontSize="small" sx={{ color: 'text.secondary', display: { xs: 'none', sm: 'block' } }} />
          </ButtonBase>
          <Menu
            anchorEl={userMenu}
            open={!!userMenu}
            onClose={() => setUserMenu(null)}
            anchorOrigin={{ vertical: 'bottom', horizontal: 'right' }}
            transformOrigin={{ vertical: 'top', horizontal: 'right' }}
            slotProps={{ paper: { sx: { mt: 1, minWidth: 240 } } }}
          >
            <Box sx={{ px: 2, py: 1 }}>
              <Typography variant="subtitle2">{employee.full_name}</Typography>
              <Typography variant="body2" sx={{ color: 'text.secondary' }}>
                {employee.company_email}
              </Typography>
              <Typography variant="caption" sx={{ color: 'text.secondary' }}>
                {titleOf({ job_title: employee.job_title, designation }) ?? APP_ROLE_LABELS[employee.app_role]}
              </Typography>
            </Box>
            <Divider />
            <ThemeModeSwitch />
            <Divider />
            {employee.login_method === 'password' && (
              <MenuItem
                onClick={() => {
                  setUserMenu(null)
                  setChangingPassword(true)
                }}
              >
                <ListItemIcon>
                  <KeyOutlinedIcon fontSize="small" />
                </ListItemIcon>
                Change password
              </MenuItem>
            )}
            <MenuItem
              onClick={() => {
                setUserMenu(null)
                signOut()
              }}
            >
              <ListItemIcon>
                <LogoutIcon fontSize="small" />
              </ListItemIcon>
              Sign out
            </MenuItem>
          </Menu>
        </Toolbar>
      </AppBar>

      <Drawer
        variant={desktop ? 'permanent' : 'temporary'}
        open={desktop || mobileOpen}
        onClose={() => setMobileOpen(false)}
        sx={{ width: navWidth, flexShrink: 0 }}
        slotProps={{ paper: { sx: { width: desktop ? navWidth : DRAWER_WIDTH, boxSizing: 'border-box', overflowX: 'hidden' } } }}
      >
        {drawer}
      </Drawer>

      <Box component="main" sx={{ flexGrow: 1, minWidth: 0, p: { xs: 2, md: 3 } }}>
        <Toolbar />
        {/* A page's first showing loads its chunk; the shell stays put. */}
        <Suspense fallback={<Loading />}>
          <Outlet />
        </Suspense>
      </Box>

      {(changingPassword || recovering) && (
        <PasswordDialog
          recovering={recovering}
          onClose={() => {
            setChangingPassword(false)
            endRecovery()
          }}
        />
      )}
    </Box>
  )
}

// Only password logins have a password to change; a reset link lands here too.
function PasswordDialog({ recovering, onClose }: { recovering: boolean; onClose: () => void }) {
  const [password, setPassword] = useState('')
  const [confirm, setConfirm] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  async function save() {
    if (password.length < PASSWORD_MIN_LENGTH) return setError(`Use at least ${PASSWORD_MIN_LENGTH} characters.`)
    if (password !== confirm) return setError('The passwords do not match.')
    setBusy(true)
    setError(null)
    const { error: saveError } = await supabase.auth.updateUser({ password })
    setBusy(false)
    if (saveError) return setError(saveError.message)
    onClose()
  }

  return (
    <FormDialog
      open
      title={recovering ? 'Set a new password' : 'Change password'}
      error={error}
      busy={busy}
      onSubmit={save}
      onClose={onClose}
    >
      <TextField
        label="New password"
        type="password"
        autoComplete="new-password"
        required
        value={password}
        onChange={(e) => setPassword(e.target.value)}
      />
      <TextField
        label="Confirm new password"
        type="password"
        autoComplete="new-password"
        required
        value={confirm}
        onChange={(e) => setConfirm(e.target.value)}
      />
    </FormDialog>
  )
}
