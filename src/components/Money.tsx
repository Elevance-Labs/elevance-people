import type { ReactNode } from 'react'
import { GlobalStyles, IconButton, Tooltip } from '@mui/material'
import VisibilityOffOutlinedIcon from '@mui/icons-material/VisibilityOffOutlined'
import VisibilityOutlinedIcon from '@mui/icons-material/VisibilityOutlined'
import { useMoneyHidden } from './useMoneyHidden'

/**
 * An amount of money (or what gives one away, like a raise's %), blurred while
 * amounts are hidden. Wrap every amount shown in the signed-in app in it; a
 * text field for one takes `className="money-input"` instead.
 */
export function Money({ children }: { children: ReactNode }) {
  return <span className="money">{children}</span>
}

// A field is readable while it is being typed in; an empty one's placeholder always.
const blurred = (
  <GlobalStyles
    styles={{
      '.money, .money-input:not(:focus-within) input:not(:placeholder-shown)': {
        filter: 'blur(0.4em)',
        userSelect: 'none',
      },
    }}
  />
)

/** The eye in the header: hides or shows every amount, open dialogs included. */
export function MoneyToggle() {
  const [hidden, toggle] = useMoneyHidden()
  const label = hidden ? 'Show amounts' : 'Hide amounts'
  return (
    <>
      {hidden && blurred}
      <Tooltip title={label}>
        <IconButton aria-label={label} onClick={toggle}>
          {hidden ? <VisibilityOffOutlinedIcon /> : <VisibilityOutlinedIcon />}
        </IconButton>
      </Tooltip>
    </>
  )
}
