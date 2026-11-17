# Dictation use cases — expected output

Put at `docs/use-cases.md`. Every row becomes a test case (input → expected).
Inputs are written the way the speech engine returns them (lowercase, no punctuation). It may also return digits ("3") — handle both.
**Default mode** unless a row says otherwise. ⚙ = must be done by rules (not the AI); ✦ = AI step.

## 1. Fillers and false starts
| # | Said | Expected | |
|---|---|---|---|
| 1.1 | um so can we move the the standup to three thirty tomorrow and i'll send the uh the zoom link | Can we move the standup to 3:30 tomorrow? I'll send the Zoom link. | ⚙✦ |
| 1.2 | uh i think hmm we should go | I think we should go. | ⚙ |
| 1.3 | so i think we should uh actually no let's ship it friday | Let's ship it Friday. | ✦ |
| 1.4 | i want to i need to talk to you | I need to talk to you. | ✦ |
| 1.5 | so basically like the plan is ready | So the plan is ready. | ✦ (Smart only; keep "like" in Light) |

## 2. Repeats
| # | Said | Expected | |
|---|---|---|---|
| 2.1 | thanks for the the draft | Thanks for the draft. | ⚙ |
| 2.2 | i i i think so | I think so. | ⚙ |
| 2.3 | can you can you send it | Can you send it? | ⚙✦ |
| 2.4 | it was very very good | It was very very good. | ⚙ keep |
| 2.5 | the pin is one one two two | The PIN is 1122. | ⚙ keep digits |
| 2.6 | bye bye see you | Bye bye, see you. | ⚙ keep |

## 3. Self-corrections
| # | Said | Expected | |
|---|---|---|---|
| 3.1 | let's ship it friday not thursday friday | Let's ship it Friday, not Thursday. | ✦ |
| 3.2 | meet at five no wait six | Meet at 6. | ⚙ |
| 3.3 | send it to priya sorry i mean rahul | Send it to Rahul. | ⚙ |
| 3.4 | the budget is ten thousand actually twelve thousand | The budget is 12,000. | ✦ |
| 3.5 | buy eggs and milk scratch that just milk | Buy just milk. | ⚙ |
| 3.6 | no that's fine | No, that's fine. | ⚙ ("no" is an answer, not a correction) |

## 4. Numbers, times, dates, money, units (inverse text normalisation)
| # | Said | Expected | |
|---|---|---|---|
| 4.1 | the meeting is at two fifteen | The meeting is at 2:15. | ⚙ |
| 4.2 | call me at ten a m | Call me at 10 am. | ⚙ |
| 4.3 | on november seventeenth | On November 17. | ⚙ |
| 4.4 | i need three things | I need three things. | ⚙ (one to nine in words, 10+ as digits) |
| 4.5 | about twenty five percent | About 25%. | ⚙ |
| 4.6 | it costs five hundred rupees | It costs ₹500. | ⚙ |
| 4.7 | fourteen dollars once | $14 once. | ⚙ |
| 4.8 | two lakh rupees | ₹2 lakh. | ⚙ (keep lakh/crore, don't convert) |
| 4.9 | i ran five k m | I ran 5 km. | ⚙ |
| 4.10 | my number is nine eight four five zero one two three four five | My number is 98450 12345. | ⚙ |
| 4.11 | version two point five | Version 2.5. | ⚙ |
| 4.12 | in twenty twenty six | In 2026. | ⚙ |
| 4.13 | he came first | He came first. | ⚙ (ordinal word stays) |

## 5. Emails, links, handles
| # | Said | Expected | |
|---|---|---|---|
| 5.1 | my email is sam at samwen dot com and the meeting is at two fifteen | My email is sam@samwen.com and the meeting is at 2:15. | ⚙ |
| 5.2 | go to october apps dot com slash support | Go to octoberapps.com/support. | ⚙ |
| 5.3 | tag at div builds on x | Tag @divbuilds on X. | ⚙ ("at" + no-space name before a platform) |
| 5.4 | we meet at the office | We meet at the office. | ⚙ ("at" stays a word) |

## 6. Questions and tone
| # | Said | Expected | |
|---|---|---|---|
| 6.1 | can we move it to tomorrow | Can we move it to tomorrow? | ✦ |
| 6.2 | do you know if it's ready | Do you know if it's ready? | ✦ |
| 6.3 | i wonder if it's ready | I wonder if it's ready. | ✦ (not a question) |
| 6.4 | that's amazing exclamation mark | That's amazing! | ⚙ |

## 7. Lists
| # | Said | Expected | |
|---|---|---|---|
| 7.1 | three things first the report second the slides third the budget | Three things:<br>1. The report<br>2. The slides<br>3. The budget | ✦ |
| 7.2 | thanks for the the draft three small things first the title is too long second | Thanks for the draft. Three small things. First, the title is too long. Second, | ✦ (unfinished list: keep as prose, don't invent item 3) |
| 7.3 | buy milk eggs and bread | Buy milk, eggs and bread. | ✦ (short series stays inline) |
| 7.4 | bullet point design review new line bullet point launch date | • Design review<br>• Launch date | ⚙ |

## 8. Names, brands, capitalisation
| # | Said | Expected | |
|---|---|---|---|
| 8.1 | send the zoom link on slack | Send the Zoom link on Slack. | ⚙ (brand list) |
| 8.2 | my iphone and macbook | My iPhone and MacBook. | ⚙ |
| 8.3 | ask divya about habitnoon | Ask Divya about HabitNoon. | ⚙ (Dictionary words) |
| 8.4 | the api uses json | The API uses JSON. | ⚙ (acronym list) |

## 9. Spoken commands
| # | Said | Expected | |
|---|---|---|---|
| 9.1 | hi comma how are you question mark | Hi, how are you? | ⚙ |
| 9.2 | first line new line second line | First line<br>Second line | ⚙ |
| 9.3 | he said quote hello end quote | He said "hello". | ⚙ |
| 9.4 | a comma separated list | A comma-separated list. | ⚙ (not a command) |

## 10. Mixed language (Indian English / Hinglish)
| # | Said | Expected | |
|---|---|---|---|
| 10.1 | kal meeting hai at three | Kal meeting hai at 3. | ✦ never translate |
| 10.2 | please do the needful by evening | Please do the needful by evening. | ✦ keep phrasing |

## 11. Modes
| # | Mode | Said | Expected |
|---|---|---|---|
| 11.1 | Chat | ok sounds good | ok sounds good |
| 11.2 | Email | hi priya new line thanks for the update | Hi Priya,<br><br>Thanks for the update. |
| 11.3 | Code | camel case user name equals open paren close paren | userName = () |
| 11.4 | Code | the the | the the (untouched) |

## 12. Never do
- Never add facts, names, numbers or words of politeness the user didn't say.
- Never translate or "fix" grammar of Indian English phrasing.
- Never finish an unfinished sentence (7.2).
- Never change meaning to resolve ambiguity — when unsure, keep the words.