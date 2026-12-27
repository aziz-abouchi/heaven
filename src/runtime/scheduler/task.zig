pub const TaskId = u64;
pub const ContinuationId = u64;
pub const ActorId = u64;
pub const Time = u64;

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

    /// Total CPU allowance for this task, when configured.
    cpu_budget_ns: ?Time = null,
    /// Cumulative measured CPU time charged to this task.
    /// Budget exhaustion is accounting only: it does not make the task resumable.
    cpu_consumed_ns: Time = 0,
    /// Optional energy allowance; consumption is not yet measured here.
    energy_budget_pj: ?u64 = null,

    // ─── D8 3a-3-c : corps executables ───
    /// Fonction `state -> valeur | (perform "yield")`.
    body_fn: ?u64 = null,
    /// Etat courant (mis a jour entre iterations).
    current_state: ?u64 = null,
    /// Etat capture par `yield` (consomme par le scheduler).
    pending_state: ?u64 = null,
    /// Opaque handle of a continuation captured by the execution runtime.
    /// The scheduler stores identity only; it does not own or serialize it.
    continuation_id: ?ContinuationId = null,
    /// Monotone per-task generation, preventing replay of stale continuation tokens.
    continuation_generation: u64 = 0,
};