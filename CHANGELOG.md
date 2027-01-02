# Changelog

## Unreleased

- Validate expanded directory patterns before discarding them. A trailing
  slash can no longer bypass the shared alternative limit or path checks.
- Preserve a leading `./` while expanding empty alternatives.
- Update the pinned minimatch dependency and check both npm reference sets.

## 0.1.0

- Select regular files below a borrowed Linux directory with strict
  expansion limits and stable ordering.
- Offer a command that writes JSON and test its results against two
  pinned glob 15.0.8 dependency sets.
