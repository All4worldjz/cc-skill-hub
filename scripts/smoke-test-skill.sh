#!/bin/bash
# Smoke Test for ClawHub Skill Security Validation
# Validates skill files against ClawHub security standards
# Updated for State Machine skill format

# Don't use set -e because arithmetic ((var++)) returns 1 when incrementing from 0

SKILL_FILE="${1:-}"
PASS_COUNT=0
FAIL_COUNT=0
WARN_COUNT=0

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

echo "=========================================="
echo " ClawHub Skill Vetter Smoke Test"
echo "=========================================="
echo ""

if [ -z "${SKILL_FILE}" ]; then
    echo -e "${RED}[ERROR]${NC} No skill file specified"
    echo "Usage: $0 <skill-file>"
    exit 1
fi

if [ ! -f "${SKILL_FILE}" ]; then
    echo -e "${RED}[ERROR]${NC} File not found: ${SKILL_FILE}"
    exit 1
fi

echo "Testing: ${SKILL_FILE}"
echo ""

# ============================================
# TEST 1: Frontmatter Validation
# ============================================
echo "--- Test 1: Frontmatter Structure ---"

# Check for frontmatter markers (only check first 15 lines)
FRONTMATTER_REGION=$(head -15 "${SKILL_FILE}")
if echo "${FRONTMATTER_REGION}" | grep -q "^---$"; then
    FRONTMATTER_START=1
    FRONTMATTER_END=$(echo "${FRONTMATTER_REGION}" | grep -n "^---$" | tail -1 | cut -d: -f1)
    
    if [ "${FRONTMATTER_END}" -le 10 ] && [ "${FRONTMATTER_END}" -gt 1 ]; then
        echo -e "${GREEN}[PASS]${NC} Frontmatter markers present - lines ${FRONTMATTER_START}-${FRONTMATTER_END}"
        ((PASS_COUNT++))
    else
        echo -e "${RED}[FAIL]${NC} Frontmatter markers malformed or too long"
        ((FAIL_COUNT++))
    fi
else
    echo -e "${RED}[FAIL]${NC} No frontmatter markers found in first 15 lines"
    ((FAIL_COUNT++))
fi

# Check for required frontmatter fields
if grep -E "^name:" "${SKILL_FILE}" | head -5 | grep -q "name:"; then
    SKILL_NAME=$(grep "^name:" "${SKILL_FILE}" | head -1 | sed 's/name: *//')
    echo -e "${GREEN}[PASS]${NC} name field present: '${SKILL_NAME}'"
    ((PASS_COUNT++))
else
    echo -e "${RED}[FAIL]${NC} Missing 'name' field in frontmatter"
    ((FAIL_COUNT++))
fi

if grep -E "^description:" "${SKILL_FILE}" | head -5 | grep -q "description:"; then
    SKILL_DESC=$(grep "^description:" "${SKILL_FILE}" | head -1 | sed 's/description: *//')
    DESC_LEN=${#SKILL_DESC}
    if [ "${DESC_LEN}" -gt 20 ]; then
        echo -e "${GREEN}[PASS]${NC} description field present - ${DESC_LEN} chars"
        ((PASS_COUNT++))
    else
        echo -e "${YELLOW}[WARN]${NC} description too short - ${DESC_LEN} chars - should be meaningful"
        ((WARN_COUNT++))
    fi
else
    echo -e "${RED}[FAIL]${NC} Missing 'description' field in frontmatter"
    ((FAIL_COUNT++))
fi

# Check for forbidden frontmatter fields
if grep -E "^type:" "${SKILL_FILE}" | head -5 | grep -q "type:"; then
    echo -e "${YELLOW}[WARN]${NC} 'type' field in frontmatter - deprecated for skills"
    ((WARN_COUNT++))
else
    echo -e "${GREEN}[PASS]${NC} No deprecated 'type' field"
    ((PASS_COUNT++))
fi

echo ""

# ============================================
# TEST 2: Security Pattern Checks
# ============================================
echo "--- Test 2: Security Patterns (ClawHub Standards) ---"

# Forbidden: Hardcoded IP addresses
IP_PATTERN='\b([0-9]{1,3}\.){3}[0-9]{1,3}\b'
if grep -E "${IP_PATTERN}" "${SKILL_FILE}" | grep -v "^#" | grep -v "127\.0\.0\.1" | grep -v "0\.0\.0\.0" | grep -v "example" > /dev/null 2>&1; then
    echo -e "${RED}[FAIL]${NC} Hardcoded IP addresses detected:"
    grep -E "${IP_PATTERN}" "${SKILL_FILE}" | grep -v "^#" | grep -v "127\.0\.0\.1" | grep -v "0\.0\.0\.0" | head -5
    ((FAIL_COUNT++))
else
    echo -e "${GREEN}[PASS]${NC} No hardcoded IP addresses"
    ((PASS_COUNT++))
fi

# Forbidden: Hardcoded secrets/tokens patterns
SECRET_PATTERNS=(
    'api_key\s*=\s*"[A-Za-z0-9_-]{20,}"'
    'token\s*=\s*"[A-Za-z0-9_-]{20,}"'
    'secret\s*=\s*"[A-Za-z0-9_-]{20,}"'
    'password\s*=\s*"[^"]+"'
    'apiKey.*=.*"[A-Za-z0-9]"'
    'Bearer\s+[A-Za-z0-9_-]{20,}'
    'xoxb-[a-zA-Z0-9-]+'  # Slack tokens
    'sk-[a-zA-Z0-9]{20,}' # OpenAI-style keys
)

SECRET_FOUND=false
for pattern in "${SECRET_PATTERNS[@]}"; do
    if grep -E "${pattern}" "${SKILL_FILE}" | grep -v "^#" | grep -v "your-key" | grep -v "your-token" | grep -v "SECRET" | grep -v "placeholder" > /dev/null 2>&1; then
        echo -e "${RED}[FAIL]${NC} Hardcoded secret pattern detected: ${pattern}"
        grep -E "${pattern}" "${SKILL_FILE}" | head -3
        SECRET_FOUND=true
        ((FAIL_COUNT++))
        break
    fi
done

if [ "${SECRET_FOUND}" = false ]; then
    echo -e "${GREEN}[PASS]${NC} No hardcoded secrets/tokens"
    ((PASS_COUNT++))
fi

# Forbidden: Hardcoded SSH host addresses
SSH_PATTERN='ssh\s+[^@]+@[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+'
if grep -E "${SSH_PATTERN}" "${SKILL_FILE}" | grep -v "^#" | grep -v "example" > /dev/null 2>&1; then
    echo -e "${RED}[FAIL]${NC} Hardcoded SSH host addresses:"
    grep -E "${SSH_PATTERN}" "${SKILL_FILE}" | head -3
    ((FAIL_COUNT++))
else
    echo -e "${GREEN}[PASS]${NC} No hardcoded SSH host addresses"
    ((PASS_COUNT++))
fi

# Forbidden: Hardcoded @ mentions that look like real users
if grep -E "@[a-zA-Z0-9_-]+@" "${SKILL_FILE}" | grep -v "admin@" | grep -v "user@" | grep -v "example@" > /dev/null 2>&1; then
    echo -e "${YELLOW}[WARN]${NC} Potential hardcoded email addresses detected"
    grep -E "@[a-zA-Z0-9_-]+@" "${SKILL_FILE}" | head -3
    ((WARN_COUNT++))
else
    echo -e "${GREEN}[PASS]${NC} No hardcoded email addresses"
    ((PASS_COUNT++))
fi

# Required: Use placeholder patterns for secrets
if grep -q "your-key" "${SKILL_FILE}" || grep -q "your-token" "${SKILL_FILE}" || grep -q "SECRET" "${SKILL_FILE}" || grep -q "<placeholder>" "${SKILL_FILE}"; then
    echo -e "${GREEN}[PASS]${NC} Uses placeholder patterns for secrets"
    ((PASS_COUNT++))
else
    echo -e "${YELLOW}[WARN]${NC} Consider using explicit placeholders for secret examples"
    ((WARN_COUNT++))
fi

echo ""

# ============================================
# TEST 3: Skill Content Structure
# ============================================
echo "--- Test 3: Skill Content Structure ---"

# Required: Has clear sections with headers
SECTION_COUNT=$(grep -c "^## " "${SKILL_FILE}")
if [ "${SECTION_COUNT}" -ge 5 ]; then
    echo -e "${GREEN}[PASS]${NC} Sufficient section structure - ${SECTION_COUNT} sections"
    ((PASS_COUNT++))
else
    echo -e "${RED}[FAIL]${NC} Insufficient section structure - ${SECTION_COUNT} sections, need >= 5"
    ((FAIL_COUNT++))
fi

# Required: Has backup/rollback mentions
if grep -qi "backup" "${SKILL_FILE}"; then
    echo -e "${GREEN}[PASS]${NC} Mentions backup procedures"
    ((PASS_COUNT++))
else
    echo -e "${RED}[FAIL]${NC} Missing backup procedures mention"
    ((FAIL_COUNT++))
fi

if grep -qi "rollback" "${SKILL_FILE}"; then
    echo -e "${GREEN}[PASS]${NC} Mentions rollback procedures"
    ((PASS_COUNT++))
else
    echo -e "${YELLOW}[WARN]${NC} Missing rollback procedures mention"
    ((WARN_COUNT++))
fi

# Required: Has verification/validation steps
if grep -qi "verify" "${SKILL_FILE}" || grep -qi "validation" "${SKILL_FILE}" || grep -qi "health" "${SKILL_FILE}"; then
    echo -e "${GREEN}[PASS]${NC} Includes verification/validation steps"
    ((PASS_COUNT++))
else
    echo -e "${RED}[FAIL]${NC} Missing verification/validation steps"
    ((FAIL_COUNT++))
fi

# Required: Has troubleshooting section
if grep -qi "troubleshoot" "${SKILL_FILE}"; then
    echo -e "${GREEN}[PASS]${NC} Includes troubleshooting section"
    ((PASS_COUNT++))
else
    echo -e "${YELLOW}[WARN]${NC} Missing troubleshooting section"
    ((WARN_COUNT++))
fi

echo ""

# ============================================
# TEST 4: Platform Coverage
# ============================================
echo "--- Test 4: Platform Coverage ---"

# Check for Linux coverage
if grep -qi "linux" "${SKILL_FILE}" || grep -q "systemctl" "${SKILL_FILE}"; then
    echo -e "${GREEN}[PASS]${NC} Covers Linux platform"
    ((PASS_COUNT++))
else
    echo -e "${YELLOW}[WARN]${NC} Missing Linux platform coverage"
    ((WARN_COUNT++))
fi

# Check for macOS coverage
if grep -qi "macos" "${SKILL_FILE}" || grep -qi "darwin" "${SKILL_FILE}" || grep -q "launchctl" "${SKILL_FILE}" || grep -q "brew" "${SKILL_FILE}"; then
    echo -e "${GREEN}[PASS]${NC} Covers macOS platform"
    ((PASS_COUNT++))
else
    echo -e "${YELLOW}[WARN]${NC} Missing macOS platform coverage"
    ((WARN_COUNT++))
fi

# Check for platform-agnostic commands
if grep -q "openclaw gateway" "${SKILL_FILE}" | head -10; then
    echo -e "${GREEN}[PASS]${NC} Uses platform-agnostic OpenClaw CLI commands"
    ((PASS_COUNT++))
else
    echo -e "${RED}[FAIL]${NC} Missing platform-agnostic CLI commands"
    ((FAIL_COUNT++))
fi

echo ""

# ============================================
# TEST 5: Command Syntax Validation
# ============================================
echo "--- Test 5: Command Syntax Validation ---"

# Check for dangerous command patterns (in bash code blocks only)
DANGER_PATTERNS=(
    'rm -rf /'
    'rm -rf \~'
    'chmod 777'
    'curl .*|.* bash'
    'wget .*|.* bash'
    'curl .*|.* sh'
    'wget .*|.* sh'
)

DANGER_FOUND=false
for pattern in "${DANGER_PATTERNS[@]}"; do
    # Only check within bash code blocks, not in general text
    if grep -E "${pattern}" "${SKILL_FILE}" | grep -v "^#" | grep -v "avoid" | grep -v "example" | grep -v "block" > /dev/null 2>&1; then
        # Verify this is actually in a code block context (not just documentation)
        MATCH_LINE=$(grep -E "${pattern}" "${SKILL_FILE}" | grep -v "^#" | grep -v "avoid" | head -1)
        if echo "${MATCH_LINE}" | grep -qE "(curl|wget).*\|.*(sh|bash)" && ! echo "${MATCH_LINE}" | grep -q '```'; then
            echo -e "${RED}[FAIL]${NC} Dangerous command pattern: ${pattern}"
            grep -E "${pattern}" "${SKILL_FILE}" | head -2
            DANGER_FOUND=true
            ((FAIL_COUNT++))
            break
        fi
    fi
done

if [ "${DANGER_FOUND}" = false ]; then
    echo -e "${GREEN}[PASS]${NC} No dangerous command patterns"
    ((PASS_COUNT++))
fi

# Check for shell script blocks
CODE_BLOCK_COUNT=$(grep -c '```bash' "${SKILL_FILE}")
if [ "${CODE_BLOCK_COUNT}" -ge 3 ]; then
    echo -e "${GREEN}[PASS]${NC} Sufficient code examples - ${CODE_BLOCK_COUNT} bash blocks"
    ((PASS_COUNT++))
else
    echo -e "${YELLOW}[WARN]${NC} Few code examples - ${CODE_BLOCK_COUNT} bash blocks"
    ((WARN_COUNT++))
fi

# Check for proper variable expansion (using ${VAR} not $VAR in complex contexts)
# Note: This is a lightweight check, not a comprehensive shell syntax validator
BAD_VAR_PATTERN='\$[A-Z_][A-Z_0-9]*[^A-Z_0-9}]'
BAD_VARS=$(grep -nE "${BAD_VAR_PATTERN}" "${SKILL_FILE}" 2>/dev/null \
    | grep -v '\${' \
    | grep -v "^[0-9]*:#" \
    | grep -v "openclaw" \
    | head -3)
if [ -n "${BAD_VARS}" ]; then
    echo -e "${YELLOW}[WARN]${NC} Some variables may need braced expansion for safety"
    echo "${BAD_VARS}" | sed 's/^/    /'
    ((WARN_COUNT++))
else
    echo -e "${GREEN}[PASS]${NC} Proper variable expansion patterns"
    ((PASS_COUNT++))
fi

echo ""

# ============================================
# TEST 6: Flexibility/Discovery Patterns
# ============================================
echo "--- Test 6: Flexibility/Discovery Patterns ---"

# Check for discovery-based commands (not hardcoded)
DISCOVERY_PATTERNS=(
    'openclaw channels list'
    'openclaw agents list'
    'openclaw models list'
    'openclaw config get'
)

DISCOVERY_COUNT=0
for pattern in "${DISCOVERY_PATTERNS[@]}"; do
    if grep -q "${pattern}" "${SKILL_FILE}"; then
        ((DISCOVERY_COUNT++))
    fi
done

if [ "${DISCOVERY_COUNT}" -ge 3 ]; then
    echo -e "${GREEN}[PASS]${NC} Uses discovery-based commands - ${DISCOVERY_COUNT}/${#DISCOVERY_PATTERNS[@]}"
    ((PASS_COUNT++))
else
    echo -e "${RED}[FAIL]${NC} Insufficient discovery commands - ${DISCOVERY_COUNT}/${#DISCOVERY_PATTERNS[@]}"
    ((FAIL_COUNT++))
fi

# Check for hardcoded agent/channel names that should be discovered
HARDCODED_PATTERNS=(
    'chief-of-staff'
    'work-hub'
    'life-hub'
    'zh-scribe'
)

HARDCODED_COUNT=0
for pattern in "${HARDCODED_PATTERNS[@]}"; do
    # Count occurrences outside of comments and examples
    COUNT=$(grep -i "${pattern}" "${SKILL_FILE}" | grep -v "^#" | grep -v "example" | grep -v "e.g." | wc -l)
    if [ "${COUNT}" -gt 3 ]; then
        ((HARDCODED_COUNT++))
        echo -e "${YELLOW}[WARN]${NC} Hardcoded reference: ${pattern} - ${COUNT} occurrences"
    fi
done

if [ "${HARDCODED_COUNT}" -eq 0 ]; then
    echo -e "${GREEN}[PASS]${NC} No hardcoded agent/channel names in commands"
    ((PASS_COUNT++))
else
    echo -e "${YELLOW}[WARN]${NC} Found ${HARDCODED_COUNT} hardcoded references - should use discovery"
    ((WARN_COUNT++))
fi

echo ""

# ============================================
# TEST 7: Dependencies Section
# ============================================
echo "--- Test 7: Dependencies Section ---"

# Check for dependencies section
if grep -qi "^## Dependencies" "${SKILL_FILE}" || grep -qi "Dependencies" "${SKILL_FILE}"; then
    echo -e "${GREEN}[PASS]${NC} Includes Dependencies section"
    ((PASS_COUNT++))
else
    echo -e "${YELLOW}[WARN]${NC} Missing Dependencies section - recommend adding upfront"
    ((WARN_COUNT++))
fi

# Check for required dependencies table
if grep -q "Node.js" "${SKILL_FILE}" && grep -q "22.14.0" "${SKILL_FILE}"; then
    echo -e "${GREEN}[PASS]${NC} Documents Node.js version requirement"
    ((PASS_COUNT++))
else
    echo -e "${RED}[FAIL]${NC} Missing Node.js version requirement documentation"
    ((FAIL_COUNT++))
fi

# Check for OpenClaw CLI requirement
if grep -q "OpenClaw CLI" "${SKILL_FILE}" || grep -q "openclaw --version" "${SKILL_FILE}"; then
    echo -e "${GREEN}[PASS]${NC} Documents OpenClaw CLI requirement"
    ((PASS_COUNT++))
else
    echo -e "${RED}[FAIL]${NC} Missing OpenClaw CLI requirement documentation"
    ((FAIL_COUNT++))
fi

# Check for pre-check commands
if grep -q "node --version" "${SKILL_FILE}" && grep -q "openclaw --version" "${SKILL_FILE}"; then
    echo -e "${GREEN}[PASS]${NC} Includes dependency verification commands"
    ((PASS_COUNT++))
else
    echo -e "${YELLOW}[WARN]${NC} Missing dependency verification commands"
    ((WARN_COUNT++))
fi

echo ""

# ============================================
# TEST 8: State Machine Structure
# ============================================
echo "--- Test 8: State Machine Structure ---"

# Check for state machine overview
if grep -qi "State Machine Overview" "${SKILL_FILE}" || grep -qi "State Machine" "${SKILL_FILE}"; then
    echo -e "${GREEN}[PASS]${NC} Includes State Machine documentation"
    ((PASS_COUNT++))
else
    echo -e "${YELLOW}[WARN]${NC} Missing State Machine overview"
    ((WARN_COUNT++))
fi

# Check for state reference/table
if grep -qi "State Reference" "${SKILL_FILE}" || grep -q "Can Resume" "${SKILL_FILE}" || grep -q "Rollback" "${SKILL_FILE}"; then
    echo -e "${GREEN}[PASS]${NC} Includes State Reference documentation"
    ((PASS_COUNT++))
else
    echo -e "${YELLOW}[WARN]${NC} Missing State Reference documentation"
    ((WARN_COUNT++))
fi

# Check for rollback procedure
if grep -qi "Rollback Procedure" "${SKILL_FILE}" || grep -qi "do_rollback" "${SKILL_FILE}"; then
    echo -e "${GREEN}[PASS]${NC} Includes Rollback Procedure"
    ((PASS_COUNT++))
else
    echo -e "${RED}[FAIL]${NC} Missing Rollback Procedure"
    ((FAIL_COUNT++))
fi

# Check for checkpoint/state file
if grep -q ".upgrade-state" "${SKILL_FILE}" || grep -qi "checkpoint" "${SKILL_FILE}"; then
    echo -e "${GREEN}[PASS]${NC} Documents checkpoint/state file"
    ((PASS_COUNT++))
else
    echo -e "${YELLOW}[WARN]${NC} Missing checkpoint documentation"
    ((WARN_COUNT++))
fi

# Check for error handling
if grep -qi "error" "${SKILL_FILE}" && grep -qi "rollback" "${SKILL_FILE}"; then
    echo -e "${GREEN}[PASS]${NC} Includes error handling with rollback"
    ((PASS_COUNT++))
else
    echo -e "${RED}[FAIL]${NC} Missing error handling documentation"
    ((FAIL_COUNT++))
fi

echo ""

# ============================================
# TEST 9: Documentation Quality
# ============================================
echo "--- Test 9: Documentation Quality ---"

# Check for official resource links
if grep -q "openclaw.ai" "${SKILL_FILE}" || grep -q "github.com/openclaw" "${SKILL_FILE}"; then
    echo -e "${GREEN}[PASS]${NC} References official OpenClaw resources"
    ((PASS_COUNT++))
else
    echo -e "${YELLOW}[WARN]${NC} Missing official resource links"
    ((WARN_COUNT++))
fi

# Check for version/change information
if grep -qi "breaking change" "${SKILL_FILE}" || grep -qi "changelog" "${SKILL_FILE}"; then
    echo -e "${GREEN}[PASS]${NC} Includes breaking change awareness"
    ((PASS_COUNT++))
else
    echo -e "${YELLOW}[WARN]${NC} Missing breaking change information"
    ((WARN_COUNT++))
fi

# Check for checklist/summary
if grep -qi "checklist" "${SKILL_FILE}" || grep -q "\[ \]" "${SKILL_FILE}"; then
    echo -e "${GREEN}[PASS]${NC} Includes actionable checklist"
    ((PASS_COUNT++))
else
    echo -e "${YELLOW}[WARN]${NC} Missing actionable checklist"
    ((WARN_COUNT++))
fi

echo ""

# ============================================
# SUMMARY
# ============================================
echo "=========================================="
echo " Test Summary"
echo "=========================================="
echo -e "${GREEN}PASS:${NC}  ${PASS_COUNT}"
echo -e "${YELLOW}WARN:${NC}  ${WARN_COUNT}"
echo -e "${RED}FAIL:${NC}  ${FAIL_COUNT}"
echo ""

TOTAL=$((PASS_COUNT + WARN_COUNT + FAIL_COUNT))
PASS_RATE=$((PASS_COUNT * 100 / TOTAL))

echo "Pass Rate: ${PASS_RATE}%"
echo ""

if [ "${FAIL_COUNT}" -eq 0 ]; then
    echo -e "${GREEN}[SUCCESS]${NC} Skill passes ClawHub security validation"
    if [ "${WARN_COUNT}" -gt 0 ]; then
        echo -e "${YELLOW}Note:${NC} ${WARN_COUNT} warnings - review for improvements"
    fi
    exit 0
else
    echo -e "${RED}[FAILED]${NC} Skill has ${FAIL_COUNT} critical issues - must fix before submission"
    exit 1
fi