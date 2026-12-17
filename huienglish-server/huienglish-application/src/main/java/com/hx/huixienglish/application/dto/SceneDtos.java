package com.hx.huixienglish.application.dto;

import java.util.List;

public final class SceneDtos {

    private SceneDtos() {
    }

    public record SceneItem(String key, String nameEn, String nameZh, String icon, String desc) {
    }

    public record CatalogPayload(List<SceneItem> scenes) {
    }

    public record SceneCatalogResponse(List<SceneItem> scenes, boolean cached) {
    }

    public record SceneWordItem(String word, String gloss, String example, String exampleZh) {
    }

    public record SceneGroup(String title, String hint, List<SceneWordItem> words) {
    }

    public record SceneWordsPayload(List<SceneGroup> groups) {
    }

    public record SceneWordsResponse(String key, String nameEn, String nameZh, String icon, String desc,
                                     List<SceneGroup> groups, boolean cached) {
    }
}
