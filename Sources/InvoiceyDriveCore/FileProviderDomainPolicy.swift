import Foundation

/// Whether the host should add or remove the Finder Locations domain.
public enum FileProviderDomainPolicy: Sendable {
  public static func needsAdd(paired: Bool, domainPresent: Bool) -> Bool {
    paired && !domainPresent
  }

  public static func needsRemove(paired: Bool, domainPresent: Bool) -> Bool {
    !paired && domainPresent
  }

  /// Bump to rebuild every installed domain once. 1 cleared the 0-byte copies
  /// left by 0.1.10; 2 clears the disk import that every launch of 0.1.11 and
  /// earlier started and left waiting.
  public static let resetEpoch = 2

  public static func needsReset(paired: Bool, domainPresent: Bool, appliedEpoch: Int) -> Bool {
    paired && domainPresent && appliedEpoch < resetEpoch
  }
}
