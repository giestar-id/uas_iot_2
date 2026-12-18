from __future__ import annotations

from collections.abc import Generator
from pathlib import Path

from sqlalchemy import create_engine, event, text
from sqlalchemy.engine import Engine
from sqlalchemy.orm import DeclarativeBase, Session, sessionmaker

from app.config import get_settings


class Base(DeclarativeBase):
    pass


def _set_sqlite_pragmas(dbapi_connection, _connection_record) -> None:
    cursor = dbapi_connection.cursor()
    cursor.execute("PRAGMA foreign_keys=ON;")
    cursor.execute("PRAGMA journal_mode=WAL;")
    cursor.execute("PRAGMA synchronous=NORMAL;")
    cursor.close()


def _build_engine(db_path: Path) -> Engine:
    db_path.parent.mkdir(parents=True, exist_ok=True)
    eng = create_engine(
        f"sqlite:///{db_path.as_posix()}",
        connect_args={"check_same_thread": False},
        future=True,
    )
    event.listen(eng, "connect", _set_sqlite_pragmas)
    return eng


settings = get_settings()
engine: Engine = _build_engine(settings.resolved_database_path)
SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine, class_=Session)


def init_db(target_engine: Engine | None = None) -> None:
    """Create storage directories and initialize all SQLite tables."""
    cfg = get_settings()
    cfg.resolved_database_path.parent.mkdir(parents=True, exist_ok=True)
    cfg.resolved_dataset_dir.mkdir(parents=True, exist_ok=True)
    cfg.resolved_models_dir.mkdir(parents=True, exist_ok=True)

    # Import models to ensure SQLAlchemy metadata is populated
    import app.models  # noqa: F401

    Base.metadata.create_all(bind=target_engine or engine)


def check_db_health(db: Session) -> bool:
    try:
        db.execute(text("SELECT 1"))
        return True
    except Exception:
        return False


def get_db() -> Generator[Session, None, None]:
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()
