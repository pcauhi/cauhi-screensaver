# Contributing

Bug reports and small, focused pull requests are welcome.

**Bugs:** open an issue with your macOS version, your Mac model, your displays,
the Look and Speed you chose, and the output of:

```sh
/usr/bin/log show --last 10m --predicate 'subsystem == "com.cauhi.screensaver"' --style compact
```

Check the output for anything private before you paste it.

**Pull requests:**

- Build both schemes (`Cauhi` and `CauhiSaverPreview`) before you send it.
- Edit `project.yml`, not the Xcode project, then run `xcodegen generate` and
  commit both.
- For a visual change, attach a screenshot or short video from the preview app.
- Keep signing identities, team IDs and local paths out of the diff.

The look follows cauhi.com, so changes to it may be declined. Forks are welcome
under a different name (see [NOTICE.md](NOTICE.md)).

By contributing you agree that your work is released under the MIT licence.
