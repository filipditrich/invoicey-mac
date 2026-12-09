import Foundation

/// Whether the host should add or remove the Finder Locations domain.
public enum FileProviderDomainPolicy: Sendable {
  public static func needsAdd(paired: Bool, domainPresent: Bool) -> Bool {
    paired && !domainPresent
  }

  public static func needsRemove(paired: Bool, domainPresent: Bool) -> Bool {
    !paired && domainPresent
  }

  /// Bump to rebuild every installed domain once. 1 clears the 0-byte copies
  /// and stale files left by 0.1.10 and earlier.
  public static let resetEpoch = 1

  public static func needsReset(paired: Bool, domainPresent: Bool, appliedEpoch: Int) -> Bool {
    paired && domainPresent && appliedEpoch < resetEpoch
  }
}
