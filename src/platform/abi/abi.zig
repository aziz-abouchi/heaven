//! Facade de la couche ABI (docs/spec/_platform.md, _metrics.md).
//!
//! Re-exporte les sous-modules. Un consommateur externe importe
//! `abi` et accede a `abi.Precision`, `abi.Profile`, etc.

pub const precision = @import("precision.zig");
pub const error_ = @import("error.zig");
pub const capability = @import("capability.zig");
pub const metric = @import("metric.zig");
pub const profile = @import("profile.zig");
pub const profile_ser = @import("profile_ser.zig");
pub const profile_tree = @import("profile_tree.zig");
pub const profile_annotations = @import("profile_annotations.zig");
pub const profile_envelope = @import("profile_envelope.zig");
pub const clock_identity = @import("clock_identity.zig");
pub const metric_rate = @import("metric_rate.zig");
pub const derived_rate = @import("derived_rate.zig");
pub const rate_limit = @import("rate_limit.zig");
pub const RateLimit = rate_limit.RateLimit;
pub const DerivedRate = derived_rate.DerivedRate;
pub const Rate = metric_rate.Rate;
pub const metric_aggregate = @import("metric_aggregate.zig");
pub const provider_contract = @import("provider_contract.zig");
pub const provider_observation = @import("provider_observation.zig");
pub const BoundObservation = provider_observation.BoundObservation;
pub const counter_ownership = @import("counter_ownership.zig");
pub const CounterLease = counter_ownership.Lease;
pub const counter_tracker = @import("counter_tracker.zig");
pub const owned_counter_stream = @import("owned_counter_stream.zig");
pub const owned_counter_stream_handle = @import("owned_counter_stream_handle.zig");
pub const OwnedCounterStreamHandle = owned_counter_stream_handle.OwnedCounterStreamHandle;
pub const OwnedCounterStream = owned_counter_stream.OwnedCounterStream;
pub const BoundCounterSample = owned_counter_stream.BoundCounterSample;
pub const CounterTracker = counter_tracker.CounterTracker;
pub const ProviderContract = provider_contract.ProviderContract;
pub const ClockIdentity = clock_identity.ClockIdentity;
pub const ClockWindow = clock_identity.Window;
pub const MetricEnvelope = profile_envelope.Envelope;

// Re-exports directs des types les plus utilises.
pub const Precision = precision.Precision;
pub const Monotonic = precision.Monotonic;
pub const Value = precision.Value;
pub const Metric = precision.Metric;

pub const PlatformError = error_.PlatformError;
pub const FailureReason = error_.FailureReason;

pub const FileCap = capability.FileCap;
pub const NetCap = capability.NetCap;
pub const EnergyCap = capability.EnergyCap;

pub const Profile = profile.Profile;
pub const ProfileId = profile.ProfileId;
pub const ProfileDiff = profile.ProfileDiff;
pub const ScopeKind = profile.ScopeKind;

pub const ProfileTree = profile_tree.ProfileTree;

pub const ProfileAnnotations = profile_annotations.ProfileAnnotations;
pub const MetricKind = profile_annotations.MetricKind;
pub const Best = profile_annotations.Best;
