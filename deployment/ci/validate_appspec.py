#!/usr/bin/env python3
"""Structural validation of the CodeDeploy EC2/Linux AppSpec.

Why this file exists
--------------------
Deployment d-207QKN66M failed on both instances in BeforeInstall with:

    permissions[0].type: invalid type: string 'file', expected a sequence

The repository AppSpec parsed fine as YAML and passed every grep-based check we
had, because `type: file` is *valid YAML* - it is only invalid against the
CodeDeploy schema. A textual search for the word "type" cannot catch that, so
this validator parses the document and checks the schema structurally: field
names, value types, allowed enumerations and required keys.

Scope: EC2/On-Premises AppSpec for `os: linux` only (version 0.0). ECS/Lambda
AppSpecs are deliberately not supported.

Dependency: PyYAML, pinned to 6.0.1. It is CI-only - this file lives under
deployment/ci/, which package_artifact.sh never stages, so neither the module
nor its dependency is shipped to an instance. buildspec.yml installs the pinned
version before the validation phase; locally, `python3 -c 'import yaml'` must
succeed (Ubuntu's python3-yaml package provides 6.0.1).

Usage:
    validate_appspec.py <path-to-appspec.yml>

Exit codes: 0 = valid, 1 = at least one schema problem, 2 = usage/tooling error.
Every problem is reported, not just the first one.
"""

import sys

try:
    import yaml
except ImportError:  # pragma: no cover - fail closed, never skip
    sys.stderr.write(
        "  FAIL  PyYAML is not available, so the AppSpec schema cannot be validated\n"
        "        install the pinned CI dependency: python3 -m pip install pyyaml==6.0.1\n"
    )
    sys.exit(2)

# Top-level keys CodeDeploy accepts for an EC2/On-Premises AppSpec. An unknown
# key is a hard error in the agent, so it is a hard error here too.
ALLOWED_TOP_LEVEL = {"version", "os", "files", "file_exists_behavior", "permissions", "hooks"}

ALLOWED_FILE_KEYS = {"source", "destination"}
FILE_EXISTS_BEHAVIORS = {"DISALLOW", "OVERWRITE", "RETAIN"}

ALLOWED_PERMISSION_KEYS = {"object", "pattern", "except", "mode", "owner", "group", "type"}
PERMISSION_TYPES = {"file", "directory"}

# Hooks an AppSpec may declare. DownloadBundle, Install, BlockTraffic and
# AllowTraffic are run by the agent itself and cannot be overridden.
ALLOWED_HOOKS = {
    "ApplicationStop",
    "BeforeInstall",
    "AfterInstall",
    "ApplicationStart",
    "ValidateService",
    "BeforeBlockTraffic",
    "AfterBlockTraffic",
    "BeforeAllowTraffic",
    "AfterAllowTraffic",
}
RESERVED_HOOKS = {"DownloadBundle", "Install", "BlockTraffic", "AllowTraffic"}

ALLOWED_HOOK_KEYS = {"location", "timeout", "runas"}

# CodeDeploy caps a single lifecycle event at 3600 seconds in TOTAL, and an entry
# that omits `timeout` falls back to the documented 3600-second default. The cap
# is therefore checked per entry AND summed per event: five 900-second scripts on
# one event are each legal but blow the event budget.
MAX_HOOK_TIMEOUT = 3600
DEFAULT_HOOK_TIMEOUT = 3600

def is_int(value):
    """True for real integers. bool is a subclass of int, so exclude it."""
    return isinstance(value, int) and not isinstance(value, bool)


def is_octal_mode(value):
    if not isinstance(value, str):
        return False
    digits = value[1:] if value.startswith("0") else value
    if not digits or len(digits) > 4:
        return False
    return all(char in "01234567" for char in digits)


def check_permission_type(index, entry, problems):
    """The P0 check: `type` must be a sequence of file/directory, never a scalar."""
    if "type" not in entry:
        # Omitted `type` is legal: CodeDeploy applies the entry to files and
        # directories. Nothing to validate.
        return
    value = entry["type"]

    if isinstance(value, str):
        problems.append(
            f"permissions[{index}].type must be a sequence, not the scalar string "
            f"'{value}' - write it as:\n"
            f"            type:\n"
            f"              - {value}"
        )
        return

    if not isinstance(value, list):
        problems.append(
            f"permissions[{index}].type must be a sequence of 'file'/'directory' "
            f"(got {type(value).__name__})"
        )
        return

    if not value:
        problems.append(
            f"permissions[{index}].type is an empty sequence; list at least one of "
            f"'file' or 'directory'"
        )
        return

    for element in value:
        if not isinstance(element, str):
            problems.append(
                f"permissions[{index}].type contains a {type(element).__name__} "
                f"({element!r}); only 'file' and 'directory' are allowed"
            )
        elif element not in PERMISSION_TYPES:
            problems.append(
                f"permissions[{index}].type contains unsupported value '{element}'; "
                f"allowed values are 'file' and 'directory'"
            )


def check_permissions(spec, problems):
    if "permissions" not in spec:
        return  # optional section
    entries = spec["permissions"]
    if not isinstance(entries, list):
        problems.append(
            f"permissions must be a sequence of mappings (got {type(entries).__name__})"
        )
        return
    if not entries:
        problems.append("permissions is an empty sequence")
        return

    for index, entry in enumerate(entries):
        if not isinstance(entry, dict):
            problems.append(
                f"permissions[{index}] must be a mapping with an 'object' key "
                f"(got {type(entry).__name__})"
            )
            continue

        unknown = sorted(set(entry) - ALLOWED_PERMISSION_KEYS)
        if unknown:
            problems.append(
                f"permissions[{index}] has unsupported key(s) {', '.join(unknown)}; "
                f"allowed keys are {', '.join(sorted(ALLOWED_PERMISSION_KEYS))}"
            )

        if "object" not in entry:
            problems.append(f"permissions[{index}] is missing the required 'object' key")
        else:
            obj = entry["object"]
            if not isinstance(obj, str) or not obj:
                problems.append(f"permissions[{index}].object must be a nonempty string")
            elif not obj.startswith("/"):
                problems.append(
                    f"permissions[{index}].object must be an absolute path (got '{obj}')"
                )

        if "pattern" in entry and not isinstance(entry["pattern"], str):
            problems.append(f"permissions[{index}].pattern must be a string")

        if "mode" in entry and not is_octal_mode(entry["mode"]):
            problems.append(
                f"permissions[{index}].mode must be a quoted octal string such as "
                f"\"0755\" (got {entry['mode']!r}); an unquoted 0755 parses as an "
                f"integer and is rejected by the agent"
            )

        for key in ("owner", "group"):
            if key in entry and not (isinstance(entry[key], str) and entry[key]):
                problems.append(f"permissions[{index}].{key} must be a nonempty string")

        if "except" in entry:
            except_value = entry["except"]
            if not isinstance(except_value, list) or not all(
                isinstance(item, str) for item in except_value
            ):
                problems.append(f"permissions[{index}].except must be a sequence of strings")

        check_permission_type(index, entry, problems)


def check_files(spec, problems):
    files = spec.get("files")
    if files is None:
        return
    if not isinstance(files, list) or not files:
        problems.append("files must be a nonempty sequence of source/destination mappings")
        return

    for index, entry in enumerate(files):
        if not isinstance(entry, dict):
            problems.append(f"files[{index}] must be a mapping with source and destination")
            continue
        unknown = sorted(set(entry) - ALLOWED_FILE_KEYS)
        if unknown:
            problems.append(
                f"files[{index}] has unsupported key(s) {', '.join(unknown)}; "
                f"only source and destination are allowed here"
            )
        for key in ("source", "destination"):
            if key not in entry:
                problems.append(f"files[{index}] is missing '{key}'")
            elif not isinstance(entry[key], str) or not entry[key]:
                problems.append(f"files[{index}].{key} must be a nonempty string")

        source = entry.get("source")
        destination = entry.get("destination")
        if isinstance(source, str) and source.startswith("/"):
            problems.append(
                f"files[{index}].source must be relative to the revision bundle "
                f"(got absolute '{source}')"
            )
        if isinstance(destination, str) and not destination.startswith("/"):
            problems.append(
                f"files[{index}].destination must be an absolute path (got '{destination}')"
            )


def check_hooks(spec, problems):
    hooks = spec.get("hooks")
    if hooks is None:
        return
    if not isinstance(hooks, dict):
        problems.append(f"hooks must be a mapping of event name to a sequence (got {type(hooks).__name__})")
        return

    for event, entries in hooks.items():
        if event in RESERVED_HOOKS:
            problems.append(
                f"hooks.{event} is run by the CodeDeploy agent and cannot be declared"
            )
            continue
        if event not in ALLOWED_HOOKS:
            problems.append(
                f"hooks.{event} is not a valid EC2/On-Premises lifecycle event; "
                f"allowed: {', '.join(sorted(ALLOWED_HOOKS))}"
            )
            continue

        if not isinstance(entries, list) or not entries:
            problems.append(
                f"hooks.{event} must be a sequence of mappings (got {type(entries).__name__})"
            )
            continue

        for index, entry in enumerate(entries):
            if not isinstance(entry, dict):
                problems.append(f"hooks.{event}[{index}] must be a mapping")
                continue

            unknown = sorted(set(entry) - ALLOWED_HOOK_KEYS)
            if unknown:
                problems.append(
                    f"hooks.{event}[{index}] has unsupported key(s) {', '.join(unknown)}; "
                    f"allowed keys are location, timeout, runas"
                )

            location = entry.get("location")
            if not isinstance(location, str) or not location:
                problems.append(f"hooks.{event}[{index}].location must be a nonempty string")
            elif location.startswith("/"):
                problems.append(
                    f"hooks.{event}[{index}].location must be relative to the revision "
                    f"bundle root (got absolute '{location}')"
                )
            elif ".." in location:
                problems.append(
                    f"hooks.{event}[{index}].location must not traverse outside the "
                    f"bundle (got '{location}')"
                )

            if "timeout" in entry:
                timeout = entry["timeout"]
                if not is_int(timeout):
                    problems.append(
                        f"hooks.{event}[{index}].timeout must be an integer number of "
                        f"seconds (got {timeout!r})"
                    )
                elif timeout < 1 or timeout > MAX_HOOK_TIMEOUT:
                    problems.append(
                        f"hooks.{event}[{index}].timeout must be between 1 and "
                        f"{MAX_HOOK_TIMEOUT} seconds (got {timeout})"
                    )

            if "runas" in entry and not (isinstance(entry["runas"], str) and entry["runas"]):
                problems.append(f"hooks.{event}[{index}].runas must be a nonempty string")

        # Sum the event's budget. An entry with no explicit timeout consumes the
        # 3600-second default, so two undeclared scripts already exceed the cap.
        event_total = 0
        counted = 0
        for entry in entries:
            timeout = entry.get("timeout", DEFAULT_HOOK_TIMEOUT)
            if not is_int(timeout):
                # Already reported above; never double-count a bad value.
                continue
            event_total += timeout
            counted += 1
        if event_total > MAX_HOOK_TIMEOUT:
            problems.append(
                f"hooks.{event} total timeout is {event_total}s across {counted} "
                f"script(s); CodeDeploy allows at most {MAX_HOOK_TIMEOUT}s for a "
                f"single lifecycle event, so reduce the individual timeouts"
            )


def validate(document):
    """Return the list of schema problems for a parsed AppSpec document."""
    problems = []

    if not isinstance(document, dict):
        return [f"the AppSpec root must be a mapping (got {type(document).__name__})"]

    unknown = sorted(set(document) - ALLOWED_TOP_LEVEL)
    if unknown:
        problems.append(
            f"unsupported top-level key(s) {', '.join(unknown)}; allowed keys are "
            f"{', '.join(sorted(ALLOWED_TOP_LEVEL))}"
        )

    # version: 0.0 parses as a float, "0.0" as a string. Both are the same value.
    version = document.get("version")
    if version is None:
        problems.append("missing required key 'version' (expected 0.0)")
    elif not (version == 0.0 or version == "0.0"):
        problems.append(f"version must be 0.0 (got {version!r})")

    if "os" not in document:
        problems.append("missing required key 'os' (expected linux)")
    elif document["os"] != "linux":
        problems.append(
            f"os must be 'linux' for an EC2/On-Premises AppSpec (got {document['os']!r})"
        )

    if "file_exists_behavior" in document:
        behavior = document["file_exists_behavior"]
        if behavior not in FILE_EXISTS_BEHAVIORS:
            problems.append(
                f"file_exists_behavior must be one of "
                f"{', '.join(sorted(FILE_EXISTS_BEHAVIORS))} (got {behavior!r})"
            )

    check_files(document, problems)
    check_permissions(document, problems)
    check_hooks(document, problems)
    return problems


def main(argv):
    if len(argv) != 2:
        sys.stderr.write("usage: validate_appspec.py <path-to-appspec.yml>\n")
        return 2

    path = argv[1]
    try:
        with open(path, "r", encoding="utf-8") as handle:
            text = handle.read()
    except OSError as error:
        sys.stderr.write(f"  FAIL  cannot read {path}: {error}\n")
        return 1

    try:
        document = yaml.safe_load(text)
    except yaml.YAMLError as error:
        sys.stderr.write(f"  FAIL  {path} is not valid YAML: {error}\n")
        return 1

    problems = validate(document)
    if problems:
        for problem in problems:
            sys.stderr.write(f"  FAIL  {problem}\n")
        return 1

    spec = document
    permission_entries = spec.get("permissions") or []
    hook_events = list((spec.get("hooks") or {}).keys())
    print(f"  ok    {path}: schema valid")
    print(f"  ok    {len(permission_entries)} permission entr(y/ies), all 'type' values are sequences")
    print(f"  ok    hooks: {', '.join(hook_events) if hook_events else 'none declared'}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
