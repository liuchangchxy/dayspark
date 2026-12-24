/// Reserved tag for the agent-authored lane.
///
/// Agents write follow-up tasks into DaySpark through MCP. Tagging every
/// task written by an agent with this reserved tag keeps those tasks clearly
/// separated from the user's own tasks in the app UI and in tag filters.
const String agentTagName = 'Agent';

/// Distinct colour used for the reserved agent tag in lists and filters.
const String agentTagColor = '#7C3AED';

bool isAgentTagName(String name) => name.trim() == agentTagName;
