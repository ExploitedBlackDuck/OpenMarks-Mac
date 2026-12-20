package org.offbydefault.openmarks;

import java.net.URI;

final class SharedLink {
    private SharedLink() {}

    static String parse(CharSequence text) {
        if (text == null || text.length() > 16384) throw new IllegalArgumentException();
        String url = null;
        for (String word : text.toString().split("\\s+")) {
            if (!word.matches("(?i)https?://.+")) continue;
            URI uri = URI.create(word);
            String authority = uri.getRawAuthority();
            if (url != null || authority == null || authority.isEmpty() || authority.contains("@") ||
                uri.getRawUserInfo() != null || word.matches(".*\\p{Cc}.*")) {
                throw new IllegalArgumentException();
            }
            url = word;
        }
        if (url == null) throw new IllegalArgumentException();
        return url;
    }
}
