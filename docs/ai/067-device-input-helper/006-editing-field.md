# 067.006 — The field that gets the keys

## Context

[004](004-keyboard.md) finds the field in the list of all elements: the one
text entry with the trait `IsEditing`. Three cases failed on real apps:

1. An app can hide its text field in another element. The search field of a
   chat app is a `GenericElement` with the trait `SearchField`. The list has
   no text entry, so `type` and `paste` refused (`text_focus`).
2. The suggestions below the search field of Settings on an iPad are modal.
   iOS then leaves out the search field, so the commands refused.
3. The `AXValue` of an empty field is its placeholder. `type abc` in a field
   with the placeholder `Search` inserted the text, but ended with
   `text_mismatch`: 9 characters were expected, and 3 were found.

## Measurements

An app answers these attribute numbers for one element. The names are ours.
Measured on iPadOS 26.7.4 and iOS 27.

| Number | On | Answer |
| --- | --- | --- |
| 3002 | the app | The first responder. Nothing when no keyboard is open. 2 to 20 ms |
| 2113 | an element | The elements that it hides from the list |
| 2216 | a text field | The visible range of the text. `{0, 0}` when it is empty, also with a placeholder. A web field gives a location of `INT_MAX` |
| 2220 | a web field | 1 while it shows its placeholder, 0 when it has text. 0 for a native field |

- In case 1, 3002 gives the text field inside, with `TextEntry`,
  `IsEditing` and the value. In case 2 it gives the search field.
- When an app makes an element of its own out of the view around the field,
  3002 gives that element. Its 2113 then has the field.
- The `objectID` of a field stays the same in later sessions, also while its
  text and its size change.
- A field can get narrower while a person writes: 279 to 249.67 points when
  the clear button appeared in case 1.

- With the fix, `type` was `matched` in case 2, and `paste` put its text in
  the field of case 1 after a tap on Allow Paste. iOS asked again for the
  next `paste` in the same app.

## Decisions

- Ask for the first responder first. Use the list of all elements, with the
  rules of 004, only when this gives no single text entry with `IsEditing`.
  Thus no field that worked before is refused now.
- When the device names the field, do not read the list. `paste` reads it
  once after Command-V, because only the list shows a permission prompt.
- An empty field counts as `""`, not as its placeholder. The check stays
  "old text + input". It is not enough that the new value is equal to the
  input: the old text could be lost.
- When both reads have an `objectID`, only an equal one is the same field.
  Another field at the same place gives `outcome_unknown`. When a read has
  none, the rules of 004 (identifier, label, position and width) apply.
- `ui` prints the value of a `GenericElement` that has the trait `SearchField`
  or `TextEntry`. Without it, the text in case 1 is only in the JSON. Other
  generic elements stay without a value, because of the status bar.

## Limits

- If a later version of iOS does not answer 2216 or 2220, the placeholder
  counts as text again: the input arrives, and the command reports
  `text_mismatch`.
- A Pinyin keyboard puts spaces in text that it did not commit yet: `sim`
  became `si m` in case 1. The command reports `text_mismatch`, as in 004.
- `ui` still does not list a hidden field, so it does not show its focus.
