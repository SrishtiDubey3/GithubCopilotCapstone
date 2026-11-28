# SYNTHETIC source (pasted text, SRC-1). Not a real project.

Statements supplied by the operator:

1. The system shall let a registered user reset a forgotten password by email.
2. The system shall lock an account after 5 failed sign-in attempts within 10 minutes.
3. Non-functional: password reset emails shall be delivered within 60 seconds.

Acceptance:
- A reset link works once and expires after 30 minutes. (traces to statement 1)
- After the fifth failed attempt, the next sign-in is refused with a lockout message. (traces to statement 2)
- A test run records delivery time for 20 reset emails, and 95 percent arrive within 60 seconds. (traces to statement 3)

Out of scope: social sign-in.
