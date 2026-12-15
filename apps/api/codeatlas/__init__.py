"""Isolated, feature-flagged CodeAtlas deterministic codebase analyzer MVP."""

from .analyzer import analyze_bundle, is_codeatlas_enabled

__all__ = ["analyze_bundle", "is_codeatlas_enabled"]
