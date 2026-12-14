import Foundation

/// Words for passphrases.
public enum Wordlist {
    /// About 2,100 Portuguese words (≈ 11 bits of entropy per word).
    public static let portuguese: [String] = portugueseText.split(whereSeparator: \.isWhitespace).map(String.init)
}
