# Alert intake

This plugin is inactive. It targets the retired klusse runner and has no cluster alert route.

- **Auth:** Alertmanager sends `Authorization: Bearer <token>`. The plugin
  compares it with the `ALERT_WEBHOOK_TOKEN` project secret and drops anything
  else without retrying.
- **Dedup:** one thread per Alertmanager group (`groupKey`). Redelivered events
  are skipped; repeats of a group are appended to its thread until the group has
  been quiet for 7 days or the thread is archived.
- **Threads:** started with the `create_thread` tool on runner `klusse`, titled
  `<alertname> · <namespace> · <date>`. Threads that tool starts join the
  Space of the thread that loads the plugin; threads from the plugin API's
  `createThread` don't.

## Loading it

Exactly one thread owns the webhook: the intake thread, an orb thread in this
project that is in the Space. It is not in `.amp/plugins/`, so other threads
don't load it. In the intake thread:

```sh
mkdir -p ~/.config/amp/plugins
cp tools/alert-intake/alert-intake.ts ~/.config/amp/plugins/
```

Then load `~/.config/amp/plugins/alert-intake.ts` with `amp.load_plugin`, and
reload it the same way after changing it. Keep the intake thread unarchived:
archiving it turns the webhook URL into a 404 until the thread is restored.

Keep the webhook URL and token private.

## Tests

```sh
bun test tools/alert-intake
```

The flake check `alert-intake` runs the same tests in CI.
