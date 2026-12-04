# Specway docs

Checks pull requests for breaking API changes and publishes your OpenAPI spec, guides and changelog to [Specway](https://specway.com) docs.

On a pull request it compares your spec with the published docs and posts one comment (updated on every push) listing what changed, with breaking changes first: removed endpoints or fields, new required parameters, changed types, response fields that may go missing. On a merge it publishes the spec, writes a changelog entry and alerts your Slack or Discord.

## Setup

1. In Specway, go to Settings, then Team, then **CLI keys**, and create a key.
2. In GitHub, add it as a repository secret named `SPECWAY_TOKEN` (Settings, then Secrets and variables, then Actions).
3. Add a workflow:

```yaml
name: API docs
on:
  pull_request:
    paths: [openapi.yaml]
  push:
    branches: [main]
    paths: [openapi.yaml]

permissions:
  contents: read
  pull-requests: write   # for the comment

jobs:
  docs:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: specway/specway-sync-action@v2
        with:
          spec: openapi.yaml
          token: ${{ secrets.SPECWAY_TOKEN }}
```

The comment looks like this:

> ### Specway: Pets API
>
> **1 breaking** · 0 added · 1 changed · 0 removed
>
> #### Breaking
>
> - `GET /pets`: New required query param `status`

## Inputs

| Input | Default | Description |
| --- | --- | --- |
| `spec` | | Path to your OpenAPI file |
| `guides` | | A folder of Markdown/MDX to publish as guides (see below) |
| `changelog` | | A `CHANGELOG.md`, or a folder with one file per post |
| `token` | | Specway workspace key. Keep it in a secret |
| `api` | | Which API (its slug), when the workspace has more than one |
| `mode` | `auto` | `auto` checks on pull requests and publishes otherwise; or `check`, `push` |
| `comment` | `true` | Post the check as a pull request comment |
| `fail-on-breaking` | `false` | Fail the check when there is a breaking change |
| `refuse-breaking` | `false` | On push, publish nothing and fail when there is a breaking change |
| `fail-on-error` | `true` | Set to `false` to warn instead of failing when Specway can't be reached |
| `cli-version` | `1` | Version of the `specway` npm package to run |
| `github-token` | `github.token` | Token used to write the comment |

## Outputs

`added`, `changed`, `removed` and `breaking`: endpoint counts (for a check, what publishing would do). They also appear in the job summary.

## Guides and changelog from your repo

Keep guides as Markdown next to your code and publish them on merge, the way Mintlify and Docusaurus repos already work:

```yaml
      - uses: specway/specway-sync-action@v2
        with:
          spec: openapi.yaml          # optional
          guides: docs
          changelog: CHANGELOG.md     # optional
          token: ${{ secrets.SPECWAY_TOKEN }}
```

- A file at the top of the folder is a section; a subfolder is a section whose files are its pages, and its `index.md` or `README.md` is the section's landing page.
- Titles come from frontmatter `title` (or `sidebar_label`) or the first `#` heading; order from `order`, `position`, `sidebar_position` or a number prefix like `01-intro.md`.
- MDX works: imports are dropped, `<Note>`, `<Tip>`, `<Warning>`, `<Info>` become callouts, other components keep their text. Raw HTML is removed.
- Each push replaces the previous push's sections and goes live at once. Sections written in the Specway editor are kept, and pages from the repo are read-only there.
- `changelog`: each `## [1.4.0] - 2026-11-30` heading in a Keep a Changelog file is a post (Unreleased is skipped), or one file per post with `title`, `date` and `tag` frontmatter. Posts update in place and are removed when they leave the file.

On a pull request the guides and changelog are only read and summarized in the job summary; nothing is published until merge.

## Several APIs

Add one step per API, each with its own `spec` and `api`.

## v1: deploy hook

If your spec is served at a URL that Specway imported from, v1 still works: it calls the API's deploy hook and Specway re-reads the URL.

```yaml
- uses: specway/specway-sync-action@v2
  with:
    sync-url: ${{ secrets.SPECWAY_SYNC_URL }}
```

Get the hook URL in Specway: open the API and click **Set up** next to Sync on push.

## License

MIT
