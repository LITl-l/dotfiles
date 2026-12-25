# Sources

Read on 2026-12-25. "Judgement" means the page argues from experience or examples and
reports no study of its own for that point.

## The rules in SKILL.md

| Rule | Source | Strength |
|---|---|---|
| `isComposing` plus 229 on Enter | [Chrome guide](https://developer.chrome.com/docs/modern-web-guidance/guides/forms/ime-safe-enter-submit), [WebKit 165004](https://bugs.webkit.org/show_bug.cgi?id=165004) | Browser behaviour. Reported fixed on WebKit's main branch in April 2026; no Safari version is named, so keep the check |
| Submit button stays enabled | [web.dev sign-in forms](https://web.dev/articles/sign-in-form-best-practices) | Guideline |
| Back undoes one filter change | [Baymard, Back button](https://baymard.com/blog/back-button-expectations) (2020) | Usability testing, shopping sites |
| Typing replaces the history entry | This skill's own rule | None |

## Thresholds and disputed points

| Question | Answer | Source |
|---|---|---|
| When to show a field error | **Disputed.** On leaving the field: [NN/g](https://www.nngroup.com/articles/errors-forms-design-guidelines/) (2019), [Baymard](https://baymard.com/research-articles/inline-form-validation) (testing, 2024). Only on submit: [GOV.UK](https://design-system.service.gov.uk/patterns/validation/), [Japan's Digital Agency](https://design.digital.go.jp/dads/components/input-text/usage/). None wants it during the first typing. Follow the product's design system | |
| Full-width and half-width input | Accept both. Show the converted value on submit or on the review step, not on leaving the field | [Digital Agency](https://design.digital.go.jp/dads/components/input-text/usage/) |
| Response times | 0.1 s feels instant, 1 s keeps the train of thought, 10 s is the limit of attention | [NN/g](https://www.nngroup.com/articles/response-times-3-important-limits/): 1993 text resting on work from 1968 to 1991, extended to the web in 2014 |
| Waiting indicator | Under 1 s none; about 2 to 10 s a spinner for one part or a skeleton for a full page; over 10 s progress with an estimate | [NN/g](https://www.nngroup.com/articles/skeleton-screens/) (2023), judgement |
| Confirm or undo | Confirm only serious acts, name the thing, put the outcome on the buttons; offer undo where possible | [NN/g](https://www.nngroup.com/articles/confirmation-dialog/) (2018), judgement |
| First focus in a dialog for a permanent act | The least destructive button | [W3C APG](https://www.w3.org/WAI/ARIA/apg/patterns/dialog-modal/) |
| Target size | 24 by 24 CSS px at AA, with exceptions for spacing and inline links; 44 by 44 at AAA | [WCAG 2.2](https://www.w3.org/WAI/WCAG22/Understanding/target-size-minimum.html) |
