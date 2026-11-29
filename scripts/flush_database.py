"""Permanently remove document data from the configured TrackX Firestore."""

import argparse
import os
import re
import sys
from itertools import islice


TRACKX_PROJECT_ID = "trackx-23"
DATABASE_ID = "(default)"
BATCH_SIZE = 100
RPC_TIMEOUT = 60


class ConfigurationError(Exception):
    """A safe message about a missing or mismatched local configuration."""


def load_database():
    if "FIRESTORE_EMULATOR_HOST" in os.environ:
        raise ConfigurationError("Unset FIRESTORE_EMULATOR_HOST before using this cloud script.")
    if os.environ.get("TRACKX_PRODUCTION_PROJECT_ID") == TRACKX_PROJECT_ID:
        raise ConfigurationError("Refusing reset because project matches TRACKX_PRODUCTION_PROJECT_ID.")

    try:
        import firebase_admin
        from firebase_admin import firestore
    except ImportError:
        raise ConfigurationError(
            "Install Firebase Admin SDK with python -m pip install firebase-admin."
        ) from None

    # Let the SDK resolve Application Default Credentials and the project. The
    # allowlist is only a validation check; it never supplies a fallback target.
    app = firebase_admin.initialize_app()
    project_id = app.project_id
    if not isinstance(project_id, str) or not re.fullmatch(
        r"[a-z][a-z0-9-]{4,28}[a-z0-9]", project_id
    ):
        raise ConfigurationError("Firebase Admin could not resolve a valid project ID.")
    print(f"Configured Firebase project: {project_id}")
    if project_id != TRACKX_PROJECT_ID:
        raise ConfigurationError(f"This script only permits TrackX ({TRACKX_PROJECT_ID}).")

    return firestore.client(app=app, database_id=DATABASE_ID)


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


def verification_passed(database):
    # Start a new server traversal. Never rely on the finished deletion iterator
    # or on the absence of visible top-level documents for verification.
    return next(existing_documents(database, database), None) is None


def main():
    argparse.ArgumentParser(description=__doc__).parse_args()
    if not sys.stdin.isatty():
        print("Error: an interactive terminal is required. No deletion started.", file=sys.stderr)
        return 2

    phase = "configuration"
    confirmed = 0
    try:
        database = load_database()
        print(f"Firestore database: {DATABASE_ID}")
        print("WARNING: This permanently deletes every Firestore document, including nested data.")
        print("Authentication accounts, Security Rules, indexes, and project settings are preserved.")
        print("Stop all writers before continuing. Committed batches cannot be undone.")
        expected = f"DELETE {TRACKX_PROJECT_ID} {DATABASE_ID}"
        try:
            answer = input(f"Type {expected} to confirm: ")
        except EOFError:
            answer = ""
        if answer != expected:
            print("Cancelled. Confirmed deletions: 0. Verification: not run.")
            return 2

        phase = "deletion"
        print("Scanning and deleting documents...", flush=True)
        for snapshots in document_batches(existing_documents(database, database)):
            delete_batch(database, snapshots)
            confirmed += len(snapshots)
            print(f"Deleted {len(snapshots)} documents. Confirmed total: {confirmed}.", flush=True)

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
