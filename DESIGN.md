---
version: alpha
name: MedReminder
description: A calm, high-legibility medication companion. Reference brand is Apple (quiet chrome, one blue accent, SF type, large touch targets). Status colors exist only because dose state (taken / due / overdue) is safety-critical and must not rely on a single hue.

colors:
  primary: { light: "#0066cc", dark: "#2997ff" }
  on-primary: { light: "#ffffff", dark: "#000000" }
  canvas: { light: "#ffffff", dark: "#000000" }
  surface: { light: "#f5f5f7", dark: "#1c1c1e" }
  ink: { light: "#1d1d1f", dark: "#f5f5f7" }
  ink-muted: { light: "#6e6e73", dark: "#98989d" }   # >= 4.5:1 on canvas
  hairline: { light: "#e0e0e0", dark: "#38383a" }
  success: { light: "#1a7f37", dark: "#30d158" }     # taken
  warning: { light: "#b25e00", dark: "#ff9f0a" }     # overdue / attention

typography:   # SwiftUI text styles so Dynamic Type works everywhere
  display: .largeTitle.weight(.semibold)
  time: .title.weight(.semibold) (monospacedDigit)
  title: .headline
  body: .body
  caption: .footnote

spacing: { xs: 4, s: 8, m: 16, l: 24, xl: 32 }
rounded: { card: 18, field: 10, pill: capsule }
touch-target-min: 44
---

## Overview
Patients open this app at the moment they take a pill. Every screen answers one question: *what do I take now?* UI chrome recedes; the dose card is the hero.

## Colors
Neutrals do the work. `primary` is the only accent: the swipe thumb, primary buttons, links. `success` and `warning` mark dose state and are always paired with an icon and a text label, never color alone.

## Components
- **SlotCard** – time (large, monospaced digits), medication lines, state chip, swipe-to-confirm + Snooze + Skip when actionable.
- **SwipeToConfirm** – 64pt capsule, 56pt thumb, completes at 85% travel. Exposes a plain Button to VoiceOver / Switch Control.
- **PrimaryButtonStyle** – filled capsule, 52pt min height. **SecondaryButtonStyle** – outlined capsule.
- Every component has default, pressed, disabled states; focus is handled by the system.

## Do's and Don'ts
- Do use `Theme.Palette` / `Theme.Space` / `Theme.Radius` only. No hex or numeric literals in views.
- Do keep one filled primary action per screen.
- Don't convey state by color alone.
- Don't add accent colors outside this palette.
- Don't use fixed font sizes; use text styles.

## Responsive behavior
iPhone portrait first. Layout is single column and scales with Dynamic Type up to accessibility sizes (cards grow vertically, nothing truncates).

## Iteration guide
Tokens live in `MedReminder/Design/Theme.swift`. Change a value here and there together.
