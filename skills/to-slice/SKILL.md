---
name: to-slice
description: Write one spec file for each slice of a request, as the input of ship-features.
argument-hint: "[what to build]"
disable-model-invocation: true
---

# To slice

Arguments: `$ARGUMENTS`. When this line shows the literal text `$ARGUMENTS`, take the arguments from the message of the user.

Turn a request into spec files that `ship-features` builds. Synthesize from what the user already said and from the code. Ask the user one question at most, and only for a split (step 5).

[spec-template.md](spec-template.md) has the template and the rule for each part. [config.md](../ship-features/config.md) has the keys that this skill reads.

1. **Request.** The request is the text after the command. Without text, take it from the current conversation. Then run the Title step of [desktop.md](../ship-features/adapters/desktop.md) with a short summary of the request, in the language of the request.
2. **Config.** Read `.ship-features.yml` in the root of the repository. Without the file, use the defaults of `config.md` and say so in the final message. `spec.dir` must be a path inside the repository: not empty, not starting with `/`, and without a part `.` or `..`. `backlog.file` and `spec.commit_to` pass the same check when they name a file. `null` is valid for them. Stop on another value and name it, before you write a file.
3. **Existing slices.** Run `git fetch <base.remote> <base.branch>`. Read `backlog.file` and `spec.commit_to` on the base branch with `git show`, when the config names them. When the request is a slice that exists there, say which one and stop.
4. **Current behavior.** Read the code that the request touches on the base branch: the schema, the models, the routes or handlers, the views and the tests of that area. Read to describe what the code does now. Choose no library, no schema and no structure.
5. **Split.** Find the parts of the scope that can ship alone, each with value for a user. When there is more than one part, propose the split as a list of slice titles with one line of scope each, and ask the user before you write. This is the only question of the skill.
6. **Write.** Write one spec for each slice to `spec.dir/<id>.md`, with the headings of `spec.headings` and the language of `report.language`. "Scope" has only the change against the current behavior of step 4. "Needs" names the slices that the code depends on. "Open questions" names each point where the request conflicts with the code or with a recorded decision, each with a proposal. "Evidence" has the facts of steps 1 and 4. Create the directory with `mkdir -p <spec.dir>`. Create each file empty with `set -C` (noclobber) first, so that the create fails when the file exists: `(set -C && : > <spec.dir>/<id>.md)`. When the create fails and the file exists, another write took the name. Then add `-2`, then `-3`, to the id and to the file name, and create again. When the create fails and the file does not exist, the cause is another one, for example a read-only directory. Then stop, and report the error. After the create passed, write the draft with `cat <draft> > <spec.dir>/<id>.md`. When that write fails, remove the file with `rm -f`, stop, and report the error. Report the path that the write created.
7. **Report.** Print the path of each file, and one command that runs them all in the call form of your agent, for example `/ship-features <path> [<path> ...]`.

Done when each file has each heading of the template, each scope bullet names one behavior, each open question has a proposal, and the command is printed.
