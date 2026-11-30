"""Clear Cloud Firestore documents in staging or erase one specified TrackX account."""

import argparse
import os
import re
import sys
from itertools import islice


LIVE_PROJECT_ID = "trackx-23"
PROJECT_ID_PATTERN = r"[a-z][a-z0-9-]{4,28}[a-z0-9]"
DATABASE_ID = "(default)"
BATCH_SIZE = 100
RPC_TIMEOUT = 60


class ConfigurationError(Exception):
    """A safe message about a missing or mismatched local configuration."""


def is_production_project(project_id):
    live_override = os.environ.get("TRACKX_PRODUCTION_PROJECT_ID", "").strip()
    return project_id == LIVE_PROJECT_ID or (
        bool(live_override) and project_id == live_override
    )


def assert_project_allowed(project_id, *, allow_production_user=False):
    if is_production_project(project_id) and not allow_production_user:
        raise ConfigurationError(
            f"Refusing reset of the live Firebase project {project_id}."
        )


def resolve_target_project(requested_project, *, single_user):
    project = (requested_project or "").strip() or os.environ.get(
        "TRACKX_STAGING_PROJECT_ID", ""
    ).strip()
    if not project:
        raise ConfigurationError(
            "Pass --project <id> or set TRACKX_STAGING_PROJECT_ID."
        )
    allow_live = single_user
    if not re.fullmatch(PROJECT_ID_PATTERN, project) or project.startswith("demo-"):
        raise ConfigurationError("Provide a valid cloud Firebase project ID.")
    assert_project_allowed(project, allow_production_user=allow_live)
    return project


def load_firebase(requested_project=None, *, allow_production_user=False):
    """Initialize Firebase Admin and return `(auth_module, firestore_client, project_id)`."""
    if "FIRESTORE_EMULATOR_HOST" in os.environ:
        raise ConfigurationError("Unset FIRESTORE_EMULATOR_HOST before using this cloud script.")
    if "FIREBASE_AUTH_EMULATOR_HOST" in os.environ:
        raise ConfigurationError("Unset FIREBASE_AUTH_EMULATOR_HOST before using this cloud script.")

    target_project = resolve_target_project(
        requested_project, single_user=allow_production_user
    )

    try:
        import firebase_admin
        from firebase_admin import auth, firestore
    except ImportError:
        raise ConfigurationError(
            "Install Firebase Admin SDK with python -m pip install 'firebase-admin>=7,<8'."
        ) from None

    # Let the SDK resolve Application Default Credentials and the project. The
    # allowlist is only a validation check; it never supplies a fallback target.
    app = firebase_admin.initialize_app()
    project_id = app.project_id
    if not isinstance(project_id, str) or not re.fullmatch(PROJECT_ID_PATTERN, project_id):
        raise ConfigurationError("Firebase Admin could not resolve a valid project ID.")
    print(f"Configured Firebase project: {project_id}")
    assert_project_allowed(project_id, allow_production_user=allow_production_user)
    if project_id != target_project:
        raise ConfigurationError(
            "The SDK-resolved project does not match the target project "
            "(check GOOGLE_CLOUD_PROJECT and Application Default Credentials)."
        )

    return auth, firestore.client(app=app, database_id=DATABASE_ID), project_id


def document_batches(references):
    references = iter(references)
    while page := list(islice(references, BATCH_SIZE)):
        yield page


def existing_documents(database, parent):
    """Yield existing documents in child-first order, even below missing parents."""
    for collection in parent.collections(timeout=RPC_TIMEOUT):
        # list_documents includes missing document references with descendants.
        # Queries such as stream() skip those parents and could miss their data.
        references = collection.list_documents(page_size=BATCH_SIZE, timeout=RPC_TIMEOUT)
        for page in document_batches(references):
            snapshots = {
                snapshot.reference.path: snapshot
                for snapshot in database.get_all(page, field_paths=[], timeout=RPC_TIMEOUT)
            }
            for reference in page:
                snapshot = snapshots[reference.path]
                yield from existing_documents(database, reference)
                if snapshot.exists:
                    yield snapshot


def delete_batch(database, snapshots):
    batch = database.batch()
    for snapshot in snapshots:
        # Fail safely if someone changes or deletes a document after enumeration.
        option = database.write_option(last_update_time=snapshot.update_time)
        batch.delete(snapshot.reference, option=option)
    batch.commit(retry=None, timeout=RPC_TIMEOUT)


def verification_passed(database, parent=None):
    # Start a new server traversal. Never rely on the finished deletion iterator
    # or on the absence of visible top-level documents for verification.
    target = database if parent is None else parent
    if next(existing_documents(database, target), None) is not None:
        return False
    if parent is not None:
        return not parent.get(field_paths=[], timeout=RPC_TIMEOUT).exists
    return True


def parse_args(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--project",
        help="Target Firebase project ID (defaults to TRACKX_STAGING_PROJECT_ID).",
    )
    target = parser.add_mutually_exclusive_group()
    target.add_argument(
        "--user-email",
        help="Erase one user's Firestore data and Firebase Auth account by email.",
    )
    target.add_argument(
        "--uid",
        help="Erase one user's Firestore data (and Auth account if present) by UID.",
    )
    parser.add_argument(
        "--allow-production-user",
        action="store_true",
        help="Permit erasing a single specified account on trackx-23/production.",
    )
    return parser.parse_args(argv)


def resolve_user(auth_module, *, user_email=None, uid=None):
    if user_email is not None:
        email = user_email.strip()
        if not email or "@" not in email:
            raise ConfigurationError("Provide a valid --user-email address.")
        try:
            record = auth_module.get_user_by_email(email)
        except auth_module.UserNotFoundError:
            raise ConfigurationError(
                f"No Firebase Authentication account exists for {email}."
            ) from None
        return record.uid, record.email or email, True

    clean_uid = (uid or "").strip()
    if not clean_uid or "/" in clean_uid or clean_uid in (".", ".."):
        raise ConfigurationError("Provide a valid single-segment --uid.")
    try:
        record = auth_module.get_user(clean_uid)
        return record.uid, record.email, True
    except auth_module.UserNotFoundError:
        return clean_uid, None, False


def delete_firestore_tree(database, parent=None):
    confirmed = 0
    target = database if parent is None else parent
    for snapshots in document_batches(existing_documents(database, target)):
        delete_batch(database, snapshots)
        confirmed += len(snapshots)
        print(
            f"Deleted {len(snapshots)} documents. Confirmed total: {confirmed}.",
            flush=True,
        )
    if parent is not None:
        parent_snapshot = parent.get(field_paths=[], timeout=RPC_TIMEOUT)
        if parent_snapshot.exists:
            delete_batch(database, [parent_snapshot])
            confirmed += 1
            print(
                f"Deleted user root document. Confirmed total: {confirmed}.",
                flush=True,
            )
    return confirmed


def confirm_action(expected):
    try:
        answer = input(f"Type {expected} to confirm: ")
    except EOFError:
        answer = ""
    if answer != expected:
        print("Cancelled. Confirmed deletions: 0. Verification: not run.")
        return False
    return True


def main(argv=None):
    args = parse_args(argv)
    if not sys.stdin.isatty():
        print("Error: an interactive terminal is required. No deletion started.", file=sys.stderr)
        return 2

    single_user = args.user_email is not None or args.uid is not None
    if args.allow_production_user and not single_user:
        print(
            "Configuration error: --allow-production-user requires --user-email or --uid. No deletion started.",
            file=sys.stderr,
        )
        return 2

    phase = "configuration"
    confirmed = 0
    try:
        auth_module, database, project_id = load_firebase(
            args.project,
            allow_production_user=single_user and args.allow_production_user,
        )
        print(f"Firestore database: {DATABASE_ID}")

        if single_user:
            uid, email, auth_exists = resolve_user(
                auth_module, user_email=args.user_email, uid=args.uid
            )
            label = email or uid
            print(f"Target UID     : {uid}")
            print(
                "Auth account   : "
                + (label if auth_exists else "not found (Firestore cleanup only)")
            )
            print(
                f"WARNING: This permanently deletes users/{uid} in Firestore"
                + (" and deletes its Firebase Auth account." if auth_exists else ".")
            )
            print("Stop active client writes for this user before continuing.")
            if not confirm_action(f"DELETE USER {project_id} {label}"):
                return 2

            user_doc = database.collection("users").document(uid)
            phase = "deletion"
            print(f"Scanning and deleting Firestore records under users/{uid}...", flush=True)
            confirmed = delete_firestore_tree(database, user_doc)

            phase = "verification"
            print("Verifying Firestore user records with a fresh server scan...", flush=True)
            if not verification_passed(database, user_doc):
                print(
                    f"Confirmed total deleted: {confirmed}. Verification failed: documents remain; Firebase Auth account preserved.",
                    file=sys.stderr,
                )
                return 3

            if auth_exists:
                phase = "auth-deletion"
                print(f"Deleting Firebase Auth account {label} ({uid})...", flush=True)
                auth_module.delete_user(uid)
                phase = "auth-verification"
                try:
                    auth_module.get_user(uid)
                    print(
                        "Firebase Auth verification failed: account still exists.",
                        file=sys.stderr,
                    )
                    return 3
                except auth_module.UserNotFoundError:
                    pass
                print(
                    f"Confirmed total deleted: {confirmed} Firestore document(s) and Firebase Auth user {label}."
                )
            else:
                print(
                    f"Confirmed total deleted: {confirmed} Firestore document(s). Verification: user subtree is empty."
                )
            return 0

        print("WARNING: This permanently deletes every Firestore document, including nested data.")
        print("Authentication accounts, Security Rules, indexes, and project settings are preserved.")
        print("Stop all writers before continuing. Committed batches cannot be undone.")
        if not confirm_action(f"DELETE {project_id} {DATABASE_ID}"):
            return 2

        phase = "deletion"
        print("Scanning and deleting documents...", flush=True)
        confirmed = delete_firestore_tree(database)

        phase = "verification"
        print("Verifying with a fresh server scan...", flush=True)
        if verification_passed(database):
            print(f"Confirmed total deleted: {confirmed}. Verification: database is empty.")
            return 0
        print(
            f"Confirmed total deleted: {confirmed}. Verification failed: documents remain.",
            file=sys.stderr,
        )
        return 3
    except ConfigurationError as error:
        print(f"Configuration error: {error} No deletion started.", file=sys.stderr)
        return 2
    except KeyboardInterrupt:
        print(
            f"\nInterrupted during {phase}. Confirmed total deleted: {confirmed}. "
            "Verification did not complete.",
            file=sys.stderr,
        )
        return 130
    except Exception as error:
        # SDK error messages may contain document paths or credential file paths.
        print(
            f"Error during {phase} ({type(error).__name__}). "
            f"Confirmed total deleted: {confirmed}. Verification did not complete.",
            file=sys.stderr,
        )
        if phase == "deletion":
            print("A batch without a server response may still have committed.", file=sys.stderr)
        return 2 if phase == "configuration" else 3


if __name__ == "__main__":
    sys.exit(main())
