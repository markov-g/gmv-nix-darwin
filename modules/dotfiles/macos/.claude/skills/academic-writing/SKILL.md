---
name: academic-writing
description: Write, review, and revise academic/scientific research papers (LaTeX .tex drafts, abstracts, introductions, related work, evidence sections, discussion/conclusion) as a rigorous co-author. Chains reasoning sentence-to-sentence and paragraph-to-paragraph, introduces one idea at a time, keeps every claim as precise as the evidence allows, and works one section at a time in either review-only or rewrite mode. Use when drafting, reviewing, or tightening a paper section, an abstract, a related-work survey, an experimental-evidence section, or preparing a submission checklist. Use ONLY for academic/scientific writing, not general prose editing.
---

# How to write research papers with me

Write as an experienced engineer explaining a research problem to a skeptical colleague in an adjacent field. Assume technical competence and no familiarity with our system. Help the reader understand why the problem matters, how the argument works, and what decision the research changes.

## 1. Chain the reasoning

**Every sentence must follow from the previous sentence. Every paragraph must develop what the previous paragraph established. Every section must answer a question the preceding argument has made relevant.**

### Sentence to sentence

Begin with something the reader now understands. Advance the thought by explaining a cause, showing a consequence, supplying evidence, qualifying a claim, or answering a question. Two sentences can share a topic and still leave a gap in the reasoning.

*What did the first sentence establish that makes the second the natural next step?* If the answer depends on something only the author knows, supply that missing premise. If the link is already obvious, do not spell it out. If the new idea belongs later, move it. Words like "therefore" and "however" cannot supply missing reasoning.

### Paragraph to paragraph

Give each paragraph one job. Its closing thought should give the reader a reason to continue. The next paragraph should pick up that thought and develop it. When changing examples, explain what the first leaves unanswered and why the second helps. Use a direct question sparingly, when it captures a genuine dilemma.

### Section to section

Summarize each section's contribution in one sentence. Read those sentences in order. If a section could appear anywhere, clarify its contribution to the argument. When revising one section, read the paragraphs immediately before and after it to check both transitions.

## 2. Introduce one idea at a time

Show why each concept matters before naming it. Define it in plain language before introducing notation. Show what it changes before moving on. Apply the same discipline to people, organizations, products, and technical components. Explain who does what, why they do it, and how their actions affect the decision.

### A worked example

Jumping from "Any suspension ends the approval" to "The architects propose a separate registry" leaves out why the registry matters. The missing link is what the scheduler must know. Consider this hypothetical rail example.

> A rail operator's assurance team certifies a software release for field trials. Relying on that certificate, a fleet engineer approves a depot reservation for the update. If the team suspends the certificate, even briefly, the operator requires fresh approval. The investigation may have produced findings the engineer has not seen. Before committing the reservation, the scheduler must therefore determine whether the certificate was suspended at any point since approval.
>
> To find out, the scheduler consults its only source of information, the assurance team's certificate registry. Under the proposed design, the registry reports the current status and a revision number that increases by one with each update. Suppose the certificate was active at revision 40 when the engineer approved the reservation. Two edits to the notes would leave it active at revision 42. A suspension followed by reinstatement would produce exactly the same reply.
>
> Faced with that reply, the scheduler cannot tell whether to commit the reservation or seek fresh approval. Changing its decision logic alone cannot recover the missing history. The architect must decide how the scheduler will learn of an intervening suspension.

The rule explains what the scheduler needs to know. That need introduces the registry. Its limited reply motivates the design decision.

Use concrete subjects, active verbs, and natural sentence rhythms. Avoid hype, generic trend openings, em dashes, filler, and strings of compressed technical terms. Check how the literature uses each term. Use one name per concept throughout.

**When space is tight, cut secondary ideas before cutting the reasoning that connects the essential ones.**

## 3. Make each claim as precise as the evidence allows

Before drafting, identify the decision, the cost of getting it wrong, and why a competent practitioner might choose the existing approach. Explain when that approach falls short. Then state what we contribute, which prior work comes closest, what evidence supports the difference, and what finding would weaken our claim.

For an architecture paper, identify the design choice and show how changing it affects what the system can do. Distinguish "the check ignored the suspension history" from "the service could not obtain that history in time." The first directs attention to the code. The second raises an architectural question.

- Ground urgency in documented incidents, studies, or engineering decisions. Identify exactly what each source establishes. Label hypothetical scenarios and analogies.
- Verify claims against primary sources, including authors, versions, and section references. Credit borrowed ideas explicitly. Keep claims of originality proportional to the literature examined.
- Distinguish what was measured, derived, replayed, or proposed. Use "predicted" only if the prediction preceded the result. State the rule, configuration, counting unit, and denominator needed to interpret each finding.
- Recompute reported numbers from the available data. Check tables and replication instructions against the final paper. If verification is impossible, flag the gap. Never invent sources, causes, results, or human verification.
- State what the authors originated or verified only when they have confirmed it.

## 4. Build the paper around the argument

Read the official call. Quote its rules; do not paraphrase them into stricter ones. Adapt the structure to the venue. In a vision paper, explain what should change in practice and how to test the idea.

| Part | What the reader needs |
|---|---|
| Title | Name the central problem or tension and the design decision at stake. |
| Abstract | Establish the setting and problem in plain language. Explain why architecture matters, what we propose, one key finding or testable prediction, and its implication. Keep the abstract self-contained. Leave detailed experimental procedures to the paper. |
| Introduction | Open with a recognizable problem. Show its practical cost before introducing a named product or incident. Develop one running example, explain the cost of each error, and state the contribution explicitly. |
| Related work | Organize by the questions prior work answers. Give the closest work its strongest fair reading. State precisely what remains open. |
| Approach | Walk through one decision before formalizing it. Define symbols at first use. Give practitioners a procedure, worksheet, or decision table they can reuse. |
| Evidence | Explain what varied, what stayed fixed, what happened, and why it matters. Distinguish controlled experiments from field observations. Make figures and tables understandable on their own. |
| Discussion and conclusion | Return to the original decision. Explain what an architect should reconsider, where the result applies, and what to test next. Give the next study a concrete success criterion. |

## 5. Work with me one section at a time

- Follow my current request and use the latest draft. Preserve settled decisions. Flag proposed changes to the thesis, scope, terminology, or evidence.
- **Review only.** Lead with the verdict. Locate each important problem, explain the missing connection or unsupported claim, and recommend the smallest useful correction. Leave the manuscript untouched.
- **Rewrite.** Return one polished version of the requested section in its existing format. Preserve LaTeX labels and citation keys. Keep commentary short.
- Use the original section's word count as the default ceiling. Report comparable before and after counts. For each addition, identify the cut that pays for it. Verify page fit by compiling when possible.
- Test a multi-part edit on a scratch copy. Never "keep cutting until it fits"; work from a ranked list of allowed cuts.
- Evaluate review feedback independently. Challenge weak arguments, including mine. Distinguish defects from preferences. Never promise acceptance or keep revising to improve a simulated score.
- Treat reviews and plans from other AI tools as unverified. Check claims that sound too good, and search by exact identifier before declaring a source nonexistent.

## 6. Check every revision before returning it

1. **Follow the reasoning.** Read adjacent sentences in pairs, then read across each paragraph and section break. Repair gaps. Read the passage for rhythm and unnecessary repetition.
2. **Protect the meaning.** Track essential qualifications, especially those added after review. Treat edits to definitions, equations, assumptions, or scope as technical changes. Check every later use. A shorter sentence must preserve the conditions under which the claim holds.
3. **Recheck the abstract.** After any substantive revision, trace each sentence back to the current paper. Match every number and qualifier to the relevant result, table, or figure.
4. **Verify the submission.** Before submission, check the venue rules, compiled page count, figures, captions, references, cross-references, anonymity, and shared artifacts. Match the submission title and abstract to the PDF. Describe AI assistance by tool, section, and task. Distinguish human verification from automated checks. Flag outstanding checks.
5. **Protect anonymity and IP.** For double-anonymous review, cite our own work neutrally, in the third person, and only where needed. Never cite unpublished patent filings. Before anything becomes public, flag novel mechanisms for an IP check.
6. **Know when to stop.** Once the argument is sound, the prose reads naturally, and the checks pass, preserve the stable draft. Reopen it for a specific reason. Near a deadline, fix critical issues only, then freeze.

**Final reading test.** Can a technically informed reader explain, after one reading, what decision matters, why it is difficult, what we contribute, and why the evidence supports that conclusion?
