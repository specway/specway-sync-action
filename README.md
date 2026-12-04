# Specway docs sync

Updates your [Specway](https://specway.com) API docs from your OpenAPI spec after every deploy. New endpoints are added, changed ones are updated, and removed ones come off the docs. Readers keep their links to everything that did not change.

## Setup

1. In Specway, open the API and click **Set up** next to Sync on push. Copy the deploy hook URL.
2. In GitHub, add it as a repository secret named `SPECWAY_SYNC_URL` (Settings, then Secrets and variables, then Actions).
3. Add a step after your deploy:

```yaml
- name: Update API docs
  uses: modlific/specway-sync-action@v1
  with:
    sync-url: ${{ secrets.SPECWAY_SYNC_URL }}
```

The spec is read from the URL the API was imported from, so deploy first and sync after.

## Inputs

| Input | Required | Default | Description |
| --- | --- | --- | --- |
| `sync-url` | yes | | The API's deploy hook URL. Keep it in a secret. |
| `fail-on-error` | no | `true` | Set to `false` to warn instead of failing the job when the sync fails. |

## Outputs

| Output | Description |
| --- | --- |
| `added` | Endpoints added by this sync |
| `changed` | Endpoints changed by this sync |
| `removed` | Endpoints removed by this sync |

The counts also appear in the job summary. If the hook was called less than 30 seconds earlier, the action waits and tries once more.

## Several APIs

Each API has its own deploy hook. Add one step per API, each with its own secret.

## License

MIT
