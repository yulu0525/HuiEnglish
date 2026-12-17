package com.hx.huixienglish.application.dto;

import java.util.List;

public final class WordDtos {

    private WordDtos() {
    }

    public record AssocItem(String word, String gloss) {
    }

    public record AssocPayload(List<AssocItem> similar, List<AssocItem> related,
                               List<AssocItem> category, List<AssocItem> scene) {
    }

    public record WordAssocResponse(String word, List<AssocItem> similar, List<AssocItem> related,
                                    List<AssocItem> category, List<AssocItem> scene, boolean cached) {
    }

    public record ExampleItem(String en, String zh, String scene) {
    }

    public record ExamplesPayload(List<ExampleItem> examples) {
    }

    public record WordExamplesResponse(String word, List<ExampleItem> examples, boolean cached) {
    }
}
