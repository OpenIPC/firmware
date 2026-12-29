# REVIEW.md

Instructions for automated code review. `best_practices.md` and `pr_compliance_checklist.yaml` say
what can merge. This file says what gets a review thread: `qodo-gate` holds a merge until every
thread is resolved, so a finding that is already answered blocks the change while someone repeats the
answer. The pull requests cited below are where that happened.

## Don't raise these

- **A hardware run the description already says is missing.** When it says which chips were run on a
  camera and which were not, the maintainers have what they need to apply §5.3 themselves (#3214, #3266).
  Do raise a description that is silent about it, or that claims a run its evidence doesn't show.
- **Behaviour the sibling boards already have.** If the change brings one more board to what the rest
  of its family, or every board with the same flash layout, already ships, that behaviour is not part
  of this change: the family's `-mno-unaligned-access` (#3174), or how `sysupgrade` treats every
  split NOR board (#3214).
- **Setup of a block inside the SoC, done for the whole family.** It is the same on every board that
  uses the chip: the on-die temperature sensor (#3266), or an audio driver that selects nothing until
  an application asks for it (#3172). Device-specific means what one board has soldered on.
- **A module or kernel option that a named companion pull request adds.** Most defconfigs fetch the
  kernel as a branch of OpenIPC/linux (`archive/$(OPENIPC_KERNEL).tar.gz`), so it arrives when the
  companion merges (#3293). Look in the companion first. Raise it if it isn't there, or if the
  description doesn't say that the companion merges first. Fetching the kernel by branch is how this
  tree works. `OF_DTOVERLAY` is OpenIPC's own option, not a misspelling of `OF_OVERLAY` (#3398).
- **A failure that an existing limit or guard already stops.** Follow the value through the whole
  file and its callers, not only the diff: auto exposure never reached the gain steps one finding was
  about (#3352), and `preflight_image_sizes()` refuses a wrong image before anything is written
  (#3214). If you can't name the input or camera state that gets past the guard, leave it out.
- **A choice that a comment or the description explains.** `sysupgrade` lets some checks pass on
  purpose when it can't learn a size (#3310), and `image.yml` dropped fixed-slot images on purpose
  (#3301). Raise it only when you can show that the reason is wrong, and say where.
- **Missing support in another tool or repository** that this diff neither adds nor breaks (#3349).
- **A finding that was already answered**, on a re-review, unless a later commit changed that code.

## Writing a finding

Say which boards, what triggers it, and what the camera then does. Open one thread per cause, even
when it shows up in several files.
