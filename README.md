# kosa8 sandbox action

**[kosa8](https://kosa8.com): Zero Trust cybersecurity infrastructure for AI agents.** Every agent sealed in its own microVM. Every action verified and recorded.

A GitHub Action that runs a command in a sealed [kosa8 Cloud](https://docs.kosa8.com/guides/cloud/)
sandbox (a microVM), prints its output, and deletes the sandbox afterwards.
Use it to run untrusted code, an AI agent's changes, or a test suite somewhere
that is not the CI runner.

It is a composite action in plain bash, `curl` and `jq` (all on GitHub's
hosted runners), with no build step and nothing downloaded at run time.

```yaml
- id: box
  uses: kosa8ai/sandbox-action@v1
  with:
    api-key: ${{ secrets.KOSA8_API_KEY }}
    template: python
    command: python3 -c "print(6 * 7)"
- run: echo "exit ${{ steps.box.outputs.exit-code }} in ${{ steps.box.outputs.sandbox-id }}"
```

## Inputs

| Input | Default | |
|---|---|---|
| `api-key` | required | A kosa8 Cloud API key (`k8c_live_…`) with the `sandboxes:write` scope. Keep it in a secret. Make one at <https://app.kosa8.com/app#keys>. |
| `command` | required | A shell line, run as `sh -c "<command>"` in the sandbox. Multi-line is fine. |
| `template` | org default | `base`, `python`, `node`, or any key from `GET /v1/templates`. |
| `timeout` | `600` | Seconds to wait for the command. Unless `keep` is true, the sandbox is also created with a TTL of `timeout + 300` s, so a cancelled job does not leave it running. |
| `keep` | `false` | `true` keeps the sandbox (no TTL) for later steps; delete it yourself. |
| `fail-on-error` | `true` | Fail the step when the command exits non-zero. |
| `api-url` | `https://api.kosa8.com` | The kosa8 Cloud API. |

## Outputs

| Output | |
|---|---|
| `exit-code` | The command's exit code. |
| `sandbox-id` | The sandbox's id (`sbx_…`). |

## Behaviour

- Output is printed when the command finishes: the API returns stdout and
  stderr together at the end of an exec today, so very long commands show
  nothing until they are done. Keep each `command` to what fits in `timeout`.
- On today's kosa8 Cloud hosts a single command must finish in about 30
  seconds, whatever `timeout` says. Split longer work into several steps
  with `keep: true`, or start it in the background and poll for a result file.
- The sandbox is deleted in an `EXIT` trap, so it goes even when the command
  fails or the step errors. If the delete itself fails, the step warns and the
  TTL removes it.
- A refusal is explained in the log. `402 payment_required` or
  `spending_cap_reached` shows the message and the page to fix it
  (<https://app.kosa8.com/#usage>).
- The key is masked in the log. Inputs reach the script as environment
  variables, never pasted into it. Do not put untrusted text (a branch name,
  a PR title) into `command` yourself: it becomes part of the shell line in
  the sandbox.
- Billing is the same as any kosa8 Cloud sandbox: per second while it runs.

A full workflow is in [`examples/sandbox.yml`](examples/sandbox.yml).

## Developing

`run.sh` is the whole action. The test runs it against a local mock of the
API (node, no network):

```sh
bash test/run-test.sh
```

## License

MIT. See [LICENSE](LICENSE).
