"""add notes to trips

Revision ID: 0013
Revises: 0012
Create Date: 2026-11-22
"""

from alembic import op

revision = "0013"
down_revision = "0012"
branch_labels = None
depends_on = None


def upgrade() -> None:
    # The owner's own notes on a trip. Private: share links never include them.
    op.execute(
        "ALTER TABLE trips ADD COLUMN notes text CHECK (notes <> '')"
    )


def downgrade() -> None:
    op.execute("ALTER TABLE trips DROP COLUMN notes")
