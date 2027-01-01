import { useState, type ReactElement } from 'react'
import { Box, ButtonBase, Typography } from '@mui/material'
import { alpha } from '@mui/material/styles'
import { readableInk } from '../theme'
import ArrowForwardIcon from '@mui/icons-material/ArrowForward'
import Diversity3OutlinedIcon from '@mui/icons-material/Diversity3Outlined'
import ReplayIcon from '@mui/icons-material/Replay'
import SchoolOutlinedIcon from '@mui/icons-material/SchoolOutlined'
import VerifiedUserOutlinedIcon from '@mui/icons-material/VerifiedUserOutlined'
import VolunteerActivismOutlinedIcon from '@mui/icons-material/VolunteerActivismOutlined'
import WorkspacePremiumOutlinedIcon from '@mui/icons-material/WorkspacePremiumOutlined'

interface Value {
  title: string
  description: string
  // What it looks like day to day, shown after "In practice:".
  practice: string
  icon: ReactElement
  // The tile's accent, and a darker shade of it that reads well as text.
  accent: string
  ink: string
}

// Word for word from section 2 of the Employee Handbook; keep the two the same.
const COMPANY_VALUES: Value[] = [
  {
    title: 'Integrity First',
    description:
      'We earn trust through candor, sound judgment, and accountability. We honor our commitments, surface risks and bad news early, and own our mistakes without spin. Doing the right thing matters most when it costs us convenience or short-term comfort.',
    practice: 'Flag a slipping estimate on Wednesday, not Friday afternoon.',
    icon: <VerifiedUserOutlinedIcon />,
    accent: '#5c6bc0',
    ink: '#3949ab',
  },
  {
    title: 'Continuous Learning',
    description:
      'We treat skill-building as part of the job, not an afterthought. We ask for direct feedback, share what we learn openly, and turn hard problems and missteps into stronger habits and sharper craft.',
    practice: 'Don’t solve the same problem twice, capture the lesson so the whole team levels up.',
    icon: <SchoolOutlinedIcon />,
    accent: '#26a69a',
    ink: '#00796b',
  },
  {
    title: 'Disciplined Excellence',
    description:
      'We do not confuse late-night heroics with quality. Excellence comes from consistent standards: clear requirements, clean handoffs, realistic commitments, and attention to detail, done reliably even on routine days and without micromanagement.',
    practice: 'Follow the process so that strong output is repeatable, not dependent on one person rescuing the release.',
    icon: <WorkspacePremiumOutlinedIcon />,
    accent: '#f0a73a',
    ink: '#b26a00',
  },
  {
    title: 'Unity & Collaboration',
    description:
      'We put the shared mission ahead of ego, silos, and credit-hoarding. We debate ideas openly so every perspective is heard, and once a decision is made, we commit fully as one team. When something breaks, we fix it together instead of trading blame.',
    practice: 'Challenge the idea hard inside the room; stand behind the call once you leave it.',
    icon: <Diversity3OutlinedIcon />,
    accent: '#ec6f8c',
    ink: '#c2185b',
  },
  {
    title: 'Customer Focus',
    description:
      'We exist to create real outcomes for the customers who rely on our work, not just close tasks. We seek to understand their goals, communicate proactively, and speak up respectfully when we see a better path, even when the honest recommendation is harder than simply saying yes.',
    practice: 'Measure decisions by whether they make the customer’s outcome stronger, not just quieter today.',
    icon: <VolunteerActivismOutlinedIcon />,
    accent: '#8e6cd8',
    ink: '#5e35b1',
  },
]

// Both faces share one grid cell, so a card is as tall as its longer face
// and the description never overflows, whatever the width.
const face = {
  gridArea: '1 / 1',
  backfaceVisibility: 'hidden',
  WebkitBackfaceVisibility: 'hidden',
  borderRadius: 3,
  p: 2.5,
  display: 'flex',
  flexDirection: 'column',
  textAlign: 'left',
} as const

function ValueCard({ value, index }: { value: Value; index: number }) {
  const [open, setOpen] = useState(false)
  const { accent, ink } = value

  return (
    <ButtonBase
      focusRipple
      aria-expanded={open}
      onClick={() => setOpen((o) => !o)}
      sx={{
        display: 'block',
        width: '100%',
        height: '100%',
        borderRadius: 3,
        perspective: '1200px',
        '&:hover .value-card': { transform: open ? 'rotateY(180deg) translateY(-2px)' : 'translateY(-2px)' },
        '&.Mui-focusVisible': { outline: `2px solid ${accent}`, outlineOffset: 2 },
      }}
    >
      <Box
        className="value-card"
        sx={{
          display: 'grid',
          height: '100%',
          transformStyle: 'preserve-3d',
          transition: 'transform 0.6s cubic-bezier(0.2, 0.7, 0.2, 1)',
          transform: open ? 'rotateY(180deg)' : 'none',
          '@media (prefers-reduced-motion: reduce)': { transition: 'none' },
        }}
      >
        {/* Front: the icon and the title only. */}
        <Box
          aria-hidden={open}
          sx={{
            ...face,
            position: 'relative',
            overflow: 'hidden',
            minHeight: 168,
            border: 1,
            borderColor: alpha(accent, 0.22),
            background: (t) => `linear-gradient(140deg, ${alpha(accent, 0.16)} 0%, ${alpha(accent, 0.04)} 70%, ${t.palette.background.paper} 100%)`,
          }}
        >
          <Typography
            aria-hidden
            sx={{
              position: 'absolute',
              top: 4,
              right: 16,
              fontSize: 64,
              fontWeight: 800,
              lineHeight: 1,
              letterSpacing: '-0.04em',
              color: alpha(accent, 0.18),
              userSelect: 'none',
            }}
          >
            {String(index + 1).padStart(2, '0')}
          </Typography>
          <Box
            sx={{
              width: 48,
              height: 48,
              borderRadius: 2.5,
              display: 'grid',
              placeItems: 'center',
              bgcolor: 'background.paper',
              color: readableInk(ink),
              boxShadow: `0 6px 16px ${alpha(accent, 0.25)}`,
              '& svg': { fontSize: 26 },
            }}
          >
            {value.icon}
          </Box>
          <Box sx={{ flexGrow: 1, minHeight: 16 }} />
          <Typography variant="subtitle1" component="h3" sx={{ fontWeight: 700, lineHeight: 1.3 }}>
            {value.title}
          </Typography>
          <Typography
            variant="caption"
            sx={{ color: readableInk(ink), fontWeight: 600, mt: 0.5, display: 'flex', alignItems: 'center', gap: 0.5 }}
          >
            Read more <ArrowForwardIcon sx={{ fontSize: 14 }} />
          </Typography>
        </Box>

        {/* Back: what the value means, and what it looks like in practice. */}
        <Box
          aria-hidden={!open}
          sx={{
            ...face,
            transform: 'rotateY(180deg)',
            border: 1,
            borderColor: alpha(accent, 0.35),
            bgcolor: 'background.paper',
            backgroundImage: `linear-gradient(160deg, ${alpha(accent, 0.1)}, ${alpha(accent, 0.02)})`,
          }}
        >
          <Typography variant="subtitle2" component="p" sx={{ color: readableInk(ink), fontWeight: 700, mb: 1 }}>
            {value.title}
          </Typography>
          <Typography variant="body2" sx={{ color: 'text.primary', lineHeight: 1.6 }}>
            {value.description}
          </Typography>
          <Typography variant="body2" sx={{ color: 'text.secondary', fontStyle: 'italic', lineHeight: 1.6, mt: 1, flexGrow: 1 }}>
            {`In practice: ${value.practice}`}
          </Typography>
          <Typography
            variant="caption"
            sx={{ color: 'text.secondary', mt: 1.5, display: 'flex', alignItems: 'center', gap: 0.5 }}
          >
            <ReplayIcon sx={{ fontSize: 14 }} /> Back
          </Typography>
        </Box>
      </Box>
    </ButtonBase>
  )
}

// A collage of the company values: titles and icons up front, each card
// flipping over to its description when someone wants to read it.
export function CompanyValues() {
  return (
    <Box
      sx={{
        display: 'grid',
        gap: 2,
        // Two wide cards over three narrow ones; a pair per row on tablets.
        gridTemplateColumns: { xs: '1fr', sm: 'repeat(2, 1fr)', md: 'repeat(6, 1fr)' },
      }}
    >
      {COMPANY_VALUES.map((value, i) => (
        <Box
          key={value.title}
          sx={{
            gridColumn: {
              xs: 'auto',
              sm: i === COMPANY_VALUES.length - 1 ? 'span 2' : 'span 1',
              md: i < 2 ? 'span 3' : 'span 2',
            },
          }}
        >
          <ValueCard value={value} index={i} />
        </Box>
      ))}
    </Box>
  )
}
