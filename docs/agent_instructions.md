# Working in a project that is built with these cmake modules

Build and test through `make` at the cmake root. The cmake root is the folder that contains the `./cmake/` submodule, not the `cmake` folder itself.

| When                      | Run                                             | cwd                  |
|---------------------------|-------------------------------------------------|----------------------|
| iterating on a change     | `make debug`                                    | cmake root           |
| running all tests         | `make test`                                     | cmake root           |
| running one kind of test  | `make test-<label>`, such as `make test-vitest` | cmake root           |
| running one test group    | `make test-group-<name>`                        | cmake root           |
| listing the kinds of test | `ctest --print-labels`                          | `<platform>/Release` |
| running one test          | `ctest -R <name>`                               | `<platform>/Release` |
| listing the tests         | `ctest -N`                                      | `<platform>/Release` |
| checking style            | `make lint`                                     | cmake root           |
| fixing formatting         | `make format`                                   | cmake root           |

`make test` builds and tests the Release tree, which is the formal result. To test the Debug tree while developing, put `debug-` in front: `make debug-test`, `make debug-test-<label>`, `make debug-test-group-<name>`, and run `ctest` in `<platform>/Debug`. `ctest` builds nothing, so build the tree first.

A package can run some of its tests as a test group, a ctest entry of its own with a label that starts with `group_`. A group that ctest lists as `Not Run (Disabled)` does not run in that tree; run it in the other one. Run a package's tests through these targets: running its test framework directly can leave groups out or skip tests without saying why.

`make test` on a clean tree also writes `test-report.txt`: one line per test, with `FAIL` in the first column for a failing one. The JUnit XML of a run is in `<platform>/Release/junit/`. Earlier runs may be in `.derammo/test-history/<platform>/<commit>/`.

## If you are working unattended

Your deliverable is a commit of `test-report.txt`. When your task is done and everything is committed, run `make test-report.txt` and commit the `test-report.txt` it writes.

- `make test-report.txt` wants a clean tree before and after its build. Commit what the build changed, such as lock files and released artifacts, and run it again.
- Compare the report with the committed one to see what your work changed.

## If the project uses npm packages

- Don't edit a `package.json`. The build writes each one from the `_package_template.json` beside it, and the templates that one extends, so an edit is overwritten by the next build. Edit the template.
- A package that depends on another package of the project gets it as a tarball that the root build packs. That is why a package is built and tested through the root build, where the packages are built in order.
- When a package changes, the lock files of the packages that depend on it change too. They belong to your change; commit them.
- `QUICK=1 make debug` skips the packages whose inputs are unchanged.
