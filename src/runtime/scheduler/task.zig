pub const TaskId = u64;
pub const ContinuationId = u64;
pub const ActorId = u64;
pub const Time = u64;

/// Value identity for one task wait registration. Treat it as scheduler-owned;
/// its fields are validated, but it is not a cryptographic capability or secret.
pub const WaitKey = struct {
    /// Stable append-only scheduler slot; avoids a linear TaskId lookup per event.
    task_index: usize,
    task_id: TaskId,
    source_id: u64,
    generation: u64,
};

pub const WaitResolution = enum {
    none,
    woken,
    cancelled,
    aborted,
    terminated,
};

pub const TaskState = enum {
    ready,
    running,
    blocked,
    /// Réservé à une tâche dont la continuation capturée est réellement
    /// reprenable. L'épuisement du budget seul ne suffit pas.
    preempted,
    finished,
    cancelled,
};

pub const Task = struct {
    id: TaskId,
    actor_id: ?ActorId = null,

    deadline_ns: ?Time = null,
    period_ns: ?Time = null,
    priority: u8 = 128,
    state: TaskState = .ready,

    /// Monotone per-task wait generation; never wraps or silently reuses a key.
    wait_generation: u64 = 0,
    /// Present only while this task is blocked on the matching event source.
    active_wait: ?WaitKey = null,
    /// State to restore if event-source registration is rolled back.
    wait_previous_state: ?TaskState = null,
    /// Outcome of the most recently resolved generation (identified by wait_generation).
    last_wait_resolution: WaitResolution = .none,

    /// Total CPU allowance for this task, when configured.
    cpu_budget_ns: ?Time = null,
    /// Cumulative measured CPU time charged to this task.
    /// Budget exhaustion is accounting only: it does not make the task resumable.
    cpu_consumed_ns: Time = 0,
    /// False until at least one valid attributed CPU sample is charged.
    /// Prevents an untouched counter from being reported as measured zero.
    cpu_accounting_initialized: bool = false,
    /// Optional energy allowance; consumption is not yet measured here.
    energy_budget_pj: ?u64 = null,

    /// Opaque handle of a continuation captured by the execution runtime.
    /// The scheduler stores identity only; it does not own or serialize it.
    continuation_id: ?ContinuationId = null,
    /// Monotone per-task generation, preventing replay of stale continuation tokens.
    continuation_generation: u64 = 0,

    // ─── D8 3a-3-c : corps executables ───
    /// Fonction `state -> valeur | (perform "yield")`.
    body_fn: ?u64 = null,
    /// Etat courant (mis a jour entre iterations).
    current_state: ?u64 = null,
    /// Etat capture par `yield` (consomme par le scheduler).
    pending_state: ?u64 = null,
};