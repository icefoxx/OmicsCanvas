"""Plugin listing uses one registry lookup; gallery cards get cached thumbnails."""
from pathlib import Path

import pytest
from PIL import Image

from plot_web.plot_registry import get_plot, load_registry, plot_index
from plot_web.server.routes import plugins as routes
from plot_web.server.settings import PLUGIN_DIR


def test_plot_index_matches_get_plot():
    registry = load_registry()
    index = plot_index(registry)
    keys = set(index) | {p.name.lower() for p in PLUGIN_DIR.iterdir() if p.is_dir()} | {"no_such_plot"}
    for key in keys:
        assert (index.get(key) or {}).get("id") == (get_plot(key, registry) or {}).get("id"), key


def test_plugin_tree_reads_registry_once(monkeypatch):
    calls = []
    real = routes.plot_index
    monkeypatch.setattr(routes, "plot_index", lambda *a, **k: calls.append(1) or real(*a, **k))
    import plot_web.server.plugins as summaries
    monkeypatch.setattr(summaries, "get_plot", lambda *a, **k: pytest.fail("get_plot called per plugin"))
    tree = routes.plugin_tree()
    assert calls == [1]
    assert sum(len(s["plugins"]) for c in tree["categories"] for s in c["subcategories"]) > 0


@pytest.fixture
def gallery(tmp_path, monkeypatch):
    monkeypatch.setattr(routes, "PLUGIN_DIR", tmp_path / "plugins")
    monkeypatch.setattr(routes, "STORAGE_DIR", tmp_path / "storage")
    folder = tmp_path / "plugins" / "demo" / "all_examples_gallery"
    folder.mkdir(parents=True)
    Image.new("RGB", (1600, 1000), "white").save(folder / "basic.png")
    return folder / "basic.png"


def test_gallery_thumbnail_is_scaled_cached_and_refreshed(gallery, tmp_path):
    response = routes.plugin_gallery_image("demo", "basic.png", w=500)
    assert response.media_type == "image/webp"
    first = Path(response.path)
    with Image.open(first) as image:
        assert image.size == (480, 300)
    assert Path(routes.plugin_gallery_image("demo", "basic.png", w=480).path) == first
    Image.new("RGB", (800, 400), "white").save(gallery)
    refreshed = Path(routes.plugin_gallery_image("demo", "basic.png", w=480).path)
    assert refreshed != first and not first.exists()
    with Image.open(refreshed) as image:
        assert image.size == (480, 240)


def test_gallery_without_width_serves_original_png(gallery):
    response = routes.plugin_gallery_image("demo", "basic.png")
    assert response.media_type == "image/png" and Path(response.path) == gallery


def test_gallery_thumbnail_never_enlarges(gallery):
    Image.new("RGB", (200, 100), "white").save(gallery)
    with Image.open(routes.plugin_gallery_image("demo", "basic.png", w=960).path) as image:
        assert image.size == (200, 100)
