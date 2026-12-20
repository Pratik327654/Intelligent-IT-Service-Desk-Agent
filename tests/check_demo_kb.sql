BEGIN READ ONLY;
WITH expected(ref,title,idx,body) AS (VALUES
('KB-001', 'Password reset', 0, 'Password reset '||chr(8212)||' For a forgotten password, open the company sign-in page from a trusted bookmark and select Forgot password. Complete identity verification using an enrolled method.'),
('KB-001', 'Password reset', 1, 'Password reset '||chr(8212)||' If verification fails, contact the helpdesk through the internal directory. Never share a password or one-time code in a ticket.'),
('KB-002', 'VPN connectivity', 0, 'VPN connectivity '||chr(8212)||' For remote access problems, check internet access, open the managed VPN client and reconnect using the company profile.'),
('KB-002', 'VPN connectivity', 1, 'VPN connectivity '||chr(8212)||' If VPN login still fails, record the time and error code for Network Operations. Do not disable endpoint protection.'),
('KB-003', 'Approved PDF reader', 0, 'Approved PDF reader '||chr(8212)||' In this fictional company, Adobe Acrobat Reader is the approved application for opening PDF files. Install it from the managed Software Center.'),
('KB-003', 'Approved PDF reader', 1, 'Approved PDF reader '||chr(8212)||' If the reader is missing from Software Center, submit a software request with your device ID. Editing PDFs requires separate license approval.'),
('KB-004', 'Email setup', 0, 'Email setup '||chr(8212)||' To configure corporate email, open the managed mail client and add your work account through company sign-in. Allow automatic configuration.'),
('KB-004', 'Email setup', 1, 'Email setup '||chr(8212)||' If mail stops syncing, compare with corporate webmail and report the last successful sync time. Do not forward work messages to personal mail.'),
('KB-005', 'MFA recovery', 0, 'MFA recovery '||chr(8212)||' For a lost authenticator, contact Identity Support through the employee directory to verify identity before resetting multifactor authentication.'),
('KB-005', 'MFA recovery', 1, 'MFA recovery '||chr(8212)||' Report lost devices or unexpected approval prompts immediately. Reject prompts you did not initiate and never disclose verification codes.'),
('KB-006', 'Software installation', 0, 'Software installation '||chr(8212)||' For a new application, search the company software catalog and use the managed installer if available.'),
('KB-006', 'Software installation', 1, 'Software installation '||chr(8212)||' For unlisted software, submit the product name, business purpose and device ID for review. Wait for approval before installing.'),
('KB-007', 'Printer troubleshooting', 0, 'Printer troubleshooting '||chr(8212)||' If a print job is stuck, confirm the correct office printer, check its display and review your print queue.'),
('KB-007', 'Printer troubleshooting', 1, 'Printer troubleshooting '||chr(8212)||' Cancel your own stalled job and retry once. If the printer remains offline, send its asset tag, location and error code to IT.'),
('KB-008', 'Office network troubleshooting', 0, 'Office network troubleshooting '||chr(8212)||' If office Wi-Fi disconnects, confirm airplane mode is off and reconnect to the managed corporate wireless profile.'),
('KB-008', 'Office network troubleshooting', 1, 'Office network troubleshooting '||chr(8212)||' If nearby colleagues are also offline, report the floor, affected area and start time to Network Operations.'),
('KB-009', 'ERP access', 0, 'ERP access '||chr(8212)||' For a single ERP sign-in problem, confirm access through the approved corporate network and check the internal application status page.'),
('KB-009', 'ERP access', 1, 'ERP access '||chr(8212)||' If multiple users cannot access ERP, escalate to Application Support with affected users, deadline and workaround availability. Do not mark an outage resolved from these instructions.'),
('KB-010', 'Account unlock', 0, 'Account unlock '||chr(8212)||' If sign-in reports a locked account, stop retrying and use Unlock account on the trusted employee sign-in page.'),
('KB-010', 'Account unlock', 1, 'Account unlock '||chr(8212)||' If the account locks again, report the time and affected device to Identity Support. Report unfamiliar sign-in activity immediately.')
), checked AS (
 SELECT e.ref,e.idx, count(*)=1 AND count(c.source_ref)=1 AND bool_and(c.title=e.title AND c.content=e.body) AS ok
 FROM expected e LEFT JOIN service_desk.approved_demo_chunks c
 ON c.source_ref=e.ref AND c.revision='demo-v1' AND c.chunk_index=e.idx
 GROUP BY e.ref,e.idx
)
SELECT count(DISTINCT ref) AS expected_articles, count(*) FILTER (WHERE ok) AS matched_chunks,
 count(*) FILTER (WHERE ok IS NOT TRUE) AS to_check,
 coalesce(string_agg(ref||'/'||idx, ', ' ORDER BY ref,idx) FILTER (WHERE ok IS NOT TRUE),'none') AS review
FROM checked;
ROLLBACK;
