create table if not exists public."ROLES" (
  id        bigint generated always as identity primary key,
  code      varchar(30)  not null unique,
  name      varchar(80)  not null
);

create table if not exists public."USERS" (
  id                   bigint generated always as identity primary key,
  role_id              bigint       not null references public."ROLES"(id),
  full_name            varchar(150) not null,
  user_name            varchar(50)  not null,
  email                varchar(254) not null,
  password_hash        varchar(255),
  job_title            varchar(100),
  failed_attempts      smallint     not null default 0,
  locked_until         timestamp,
  last_login_at        timestamp,
  is_active            boolean      not null default true,
  must_change_password boolean      not null default false,
  constraint "chk_USERS_user_name_lower" check (user_name = lower(user_name)),
  constraint "chk_USERS_email_lower"     check (email = lower(email))
);

alter table public."USERS"
  add column if not exists locale varchar(2) not null default 'es'
  constraint "chk_USERS_locale" check (locale in ('es', 'en'));

alter table public."USERS" alter column password_hash drop not null;

alter table public."USERS"
  add column if not exists has_password boolean
  generated always as (password_hash is not null) stored;

alter table public."USERS" add column if not exists sessions_valid_after timestamp;

create table if not exists public."USER_TOKENS" (
  id         bigint      generated always as identity primary key,
  user_id    bigint      not null references public."USERS"(id) on delete cascade,
  purpose    varchar(10) not null,
  token_hash char(64)    not null unique,
  expires_at timestamp   not null,
  used_at    timestamp,
  created_by bigint      references public."USERS"(id) on delete set null,
  created_at timestamp   not null default now(),
  constraint "chk_USER_TOKENS_purpose" check (purpose in ('INVITE', 'RESET'))
);

create index if not exists "idx_USER_TOKENS_user_id_purpose"
  on public."USER_TOKENS" (user_id, purpose);

create table if not exists public."POLICY_ACCEPTANCES" (
  id             bigint      generated always as identity primary key,
  user_id        bigint      not null references public."USERS"(id) on delete cascade,
  policy_code    varchar(20) not null,
  policy_version varchar(20) not null,
  accepted_at    timestamp   not null default now(),
  ip_address     varchar(64),
  user_agent     varchar(400),
  constraint "chk_POLICY_ACCEPTANCES_policy_code" check (policy_code in ('PRIVACY')),
  constraint "uq_POLICY_ACCEPTANCES_user_policy_version" unique (user_id, policy_code, policy_version)
);

create index if not exists "idx_USERS_role_id" on public."USERS" (role_id);
create index if not exists "idx_USERS_is_active" on public."USERS" (is_active);
create unique index if not exists "idx_USERS_lower_user_name" on public."USERS" (lower(user_name));
create unique index if not exists "idx_USERS_lower_email" on public."USERS" (lower(email));

create table if not exists public."COMPANIES" (
  id         bigint       generated always as identity primary key,
  legal_name varchar(200) not null,
  trade_name varchar(150) not null,
  rfc        varchar(13),
  is_active  boolean      not null default true,
  constraint "chk_COMPANIES_rfc_length" check (rfc is null or char_length(rfc) in (12, 13)),
  constraint "chk_COMPANIES_rfc_upper"  check (rfc is null or rfc = upper(rfc))
);

create unique index if not exists "idx_COMPANIES_rfc"
  on public."COMPANIES" (rfc) where rfc is not null;
create unique index if not exists "idx_COMPANIES_lower_legal_name"
  on public."COMPANIES" (lower(legal_name));
create index if not exists "idx_COMPANIES_is_active" on public."COMPANIES" (is_active);

alter table public."COMPANIES"
  add column if not exists allowed_email_domains text[] not null default '{}';

create table if not exists public."CLIENTS" (
  id            bigint generated always as identity primary key,
  company_id    bigint       not null references public."COMPANIES"(id),
  client_name   varchar(150) not null,
  contact_email varchar(150),
  user_id       bigint       references public."USERS"(id) on delete set null,
  is_active     boolean      not null default true
);

create index if not exists "idx_CLIENTS_company_id" on public."CLIENTS" (company_id);
create index if not exists "idx_CLIENTS_user_id" on public."CLIENTS" (user_id);

create unique index if not exists "idx_CLIENTS_company_id_lower_client_name"
  on public."CLIENTS" (company_id, lower(client_name));

create table if not exists public."PROJECTS" (
  id           bigint generated always as identity primary key,
  client_id    bigint       not null references public."CLIENTS"(id),
  manager_id   bigint       references public."USERS"(id),
  project_name varchar(150) not null,
  code         varchar(40),
  status       varchar(20)  not null default 'ACTIVE',
  start_date   date,
  end_date     date,
  closed_at    timestamp,
  closed_by    bigint       references public."USERS"(id),
  constraint "chk_PROJECTS_dates" check (end_date is null or start_date is null or end_date >= start_date),
  constraint "chk_PROJECTS_status" check (status in ('ACTIVE', 'CLOSED')),
  constraint "chk_PROJECTS_closed_requires_end_date"
    check (status <> 'CLOSED' or end_date is not null)
);

create index if not exists "idx_PROJECTS_manager_id" on public."PROJECTS" (manager_id);
create index if not exists "idx_PROJECTS_status" on public."PROJECTS" (status);
create unique index if not exists "idx_PROJECTS_client_id_project_name"
  on public."PROJECTS" (client_id, project_name);

create table if not exists public."PROJECT_ASSIGNMENTS" (
  id            bigint generated always as identity primary key,
  project_id    bigint         not null references public."PROJECTS"(id),
  consultant_id bigint         not null references public."USERS"(id),
  pay_rate      numeric(10, 2) not null,
  currency      char(3)        not null default 'USD',
  rate_period   varchar(5)     not null default 'MONTH',
  start_date    date           not null,
  end_date      date,
  is_active     boolean        not null default true,
  assignment_code varchar(50),
  contract_type       varchar(12)   not null default 'CONTRACTOR',
  country_code        char(2)       not null default 'MX',
  hours_divisor       numeric(6, 2) not null default 240,
  daily_hours         numeric(4, 2) not null default 8,
  overtime_multiplier numeric(4, 2) not null default 2,
  holiday_multiplier  numeric(4, 2) not null default 2,
  constraint "chk_PROJECT_ASSIGNMENTS_pay_rate" check (pay_rate >= 0),
  constraint "chk_PROJECT_ASSIGNMENTS_rate_period" check (rate_period in ('HOUR', 'MONTH', 'YEAR')),
  constraint "chk_PROJECT_ASSIGNMENTS_dates" check (end_date is null or end_date >= start_date),
  constraint "chk_PROJECT_ASSIGNMENTS_contract_type"
    check (contract_type in ('CONTRACTOR', 'PAYROLL')),
  constraint "chk_PROJECT_ASSIGNMENTS_country_code" check (country_code ~ '^[A-Z]{2}$'),
  constraint "chk_PROJECT_ASSIGNMENTS_pay_terms" check (
    hours_divisor > 0 and
    daily_hours between 1 and 24 and
    overtime_multiplier between 1 and 10 and
    holiday_multiplier between 1 and 10
  )
);

create index if not exists "idx_PROJECT_ASSIGNMENTS_consultant_id"
  on public."PROJECT_ASSIGNMENTS" (consultant_id);
create unique index if not exists "idx_PROJECT_ASSIGNMENTS_project_id_consultant_id_start_date"
  on public."PROJECT_ASSIGNMENTS" (project_id, consultant_id, start_date);

create table if not exists public."ASSIGNMENT_RATE_CHANGES" (
  id             bigint         generated always as identity primary key,
  assignment_id  bigint         not null references public."PROJECT_ASSIGNMENTS"(id) on delete cascade,
  effective_from date           not null,
  pay_rate       numeric(10, 2) not null,
  rate_period    varchar(5)     not null,
  created_by     bigint         references public."USERS"(id) on delete set null,
  created_at     timestamp      not null default now(),
  constraint "chk_ASSIGNMENT_RATE_CHANGES_pay_rate" check (pay_rate >= 0),
  constraint "chk_ASSIGNMENT_RATE_CHANGES_rate_period" check (rate_period in ('HOUR', 'MONTH', 'YEAR'))
);

create unique index if not exists "idx_ASSIGNMENT_RATE_CHANGES_assignment_id_effective_from"
  on public."ASSIGNMENT_RATE_CHANGES" (assignment_id, effective_from);

create table if not exists public."PROJECT_APPROVAL_STEPS" (
  id             bigint      generated always as identity primary key,
  project_id     bigint      not null references public."PROJECTS"(id),
  seq            smallint    not null,
  approver_type  varchar(20) not null,
  user_id        bigint      references public."USERS"(id),
  role_id        bigint      references public."ROLES"(id),
  client_id      bigint      references public."CLIENTS"(id),
  approver_email varchar(254),
  approver_name  varchar(150),
  is_active      boolean     not null default true,
  constraint "chk_PROJECT_APPROVAL_STEPS_seq" check (seq between 1 and 10),
  constraint "chk_PROJECT_APPROVAL_STEPS_approver_type"
    check (approver_type in ('CLIENT_EMAIL', 'USER', 'ROLE')),
  constraint "chk_PROJECT_APPROVAL_STEPS_approver_ref" check (
    (approver_type = 'USER'
       and user_id is not null and role_id is null and client_id is null
       and approver_email is null) or
    (approver_type = 'ROLE'
       and role_id is not null and user_id is null and client_id is null
       and approver_email is null) or
    (approver_type = 'CLIENT_EMAIL'
       and client_id is not null and user_id is null and role_id is null
       and approver_email is not null)
  ),
  constraint "chk_PROJECT_APPROVAL_STEPS_approver_email" check (
    approver_email is null or (
      approver_email = lower(approver_email) and
      approver_email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[a-z]{2,}$'
    )
  )
);

create unique index if not exists "idx_PROJECT_APPROVAL_STEPS_project_id_seq"
  on public."PROJECT_APPROVAL_STEPS" (project_id, seq);
create unique index if not exists "idx_PROJECT_APPROVAL_STEPS_project_id_user_id"
  on public."PROJECT_APPROVAL_STEPS" (project_id, user_id) where user_id is not null;
create unique index if not exists "idx_PROJECT_APPROVAL_STEPS_project_id_role_id"
  on public."PROJECT_APPROVAL_STEPS" (project_id, role_id) where role_id is not null;
create unique index if not exists "idx_PROJECT_APPROVAL_STEPS_project_id_client_id"
  on public."PROJECT_APPROVAL_STEPS" (project_id, client_id) where client_id is not null;
create unique index if not exists "idx_PROJECT_APPROVAL_STEPS_project_id_approver_email"
  on public."PROJECT_APPROVAL_STEPS" (project_id, approver_email) where approver_email is not null;

create table if not exists public."TIMESHEETS" (
  id              bigint        generated always as identity primary key,
  assignment_id   bigint        not null references public."PROJECT_ASSIGNMENTS"(id),
  submission_code varchar(30)   unique,
  current_seq     smallint,
  week_start_date date          not null,
  week_end_date   date          not null,
  status          varchar(20)   not null default 'DRAFT',
  total_hours     numeric(6, 2) not null default 0,
  cycle_no        smallint      not null default 1,
  submitted_at    timestamp,
  closed_at       timestamp,
  created_at      timestamp     not null default now(),
  updated_at      timestamp     not null default now(),
  constraint "chk_TIMESHEETS_status" check (
    status in ('DRAFT', 'SUBMITTED', 'IN_REVIEW', 'REJECTED', 'APPROVED', 'CLOSED', 'PAID')
  ),
  constraint "chk_TIMESHEETS_week_start_monday" check (extract(isodow from week_start_date) = 1),
  constraint "chk_TIMESHEETS_week_end_sunday"   check (extract(isodow from week_end_date) = 7),
  constraint "chk_TIMESHEETS_week_span"         check (week_end_date = week_start_date + 6),
  constraint "chk_TIMESHEETS_cycle_no"          check (cycle_no >= 1),
  constraint "chk_TIMESHEETS_total_hours"       check (total_hours >= 0)
);

create index if not exists "idx_TIMESHEETS_status" on public."TIMESHEETS" (status);
create index if not exists "idx_TIMESHEETS_week_start_date" on public."TIMESHEETS" (week_start_date);
create unique index if not exists "idx_TIMESHEETS_assignment_id_week_start_date"
  on public."TIMESHEETS" (assignment_id, week_start_date);

create table if not exists public."TIMESHEET_DAYS" (
  id           bigint        generated always as identity primary key,
  timesheet_id bigint        not null references public."TIMESHEETS"(id) on delete cascade,
  work_date    date          not null,
  total_hours  numeric(4, 2) not null default 0,
  note         text,
  constraint "chk_TIMESHEET_DAYS_total_hours" check (total_hours >= 0)
);

create unique index if not exists "idx_TIMESHEET_DAYS_timesheet_id_work_date"
  on public."TIMESHEET_DAYS" (timesheet_id, work_date);

create table if not exists public."TIMESHEET_ACTIVITIES" (
  id         bigint        generated always as identity primary key,
  day_id     bigint        not null references public."TIMESHEET_DAYS"(id) on delete cascade,
  line_no    smallint      not null,
  hours      numeric(4, 2) not null,
  activity   text          not null,
  created_at timestamp     not null default now(),
  constraint "chk_TIMESHEET_ACTIVITIES_hours" check (
    hours >= 0.25 and hours <= 8 and mod(hours, 0.25) = 0
  ),
  constraint "chk_TIMESHEET_ACTIVITIES_line_no" check (line_no >= 1)
);

create unique index if not exists "idx_TIMESHEET_ACTIVITIES_day_id_line_no"
  on public."TIMESHEET_ACTIVITIES" (day_id, line_no);

create table if not exists public."TIMESHEET_APPROVALS" (
  id                 bigint      generated always as identity primary key,
  timesheet_id       bigint      not null references public."TIMESHEETS"(id) on delete cascade,
  step_id            bigint      references public."PROJECT_APPROVAL_STEPS"(id) on delete set null,
  seq                smallint    not null,
  cycle_no           smallint    not null default 1,
  approver_type      varchar(20) not null,
  approver_id        bigint      references public."USERS"(id),
  approver_role_code varchar(30),
  approver_email     varchar(254),
  approver_name      varchar(150),
  status             varchar(24) not null default 'PENDING',
  resolved_via       varchar(20),
  review_no          smallint    not null default 0,
  comments           text,
  decided_at         timestamp,
  decided_by         bigint      references public."USERS"(id),
  constraint "chk_TIMESHEET_APPROVALS_approver_type"
    check (approver_type in ('CLIENT_EMAIL', 'USER', 'ROLE')),
  constraint "chk_TIMESHEET_APPROVALS_status" check (
    status in ('PENDING', 'APPROVED', 'REJECTED_TO_PREVIOUS', 'REJECTED_TO_CONSULTANT')
  ),
  constraint "chk_TIMESHEET_APPROVALS_resolved_via"
    check (resolved_via is null or resolved_via in ('EMAIL_AUTO', 'PM_MANUAL', 'USER_ACTION')),
  constraint "chk_TIMESHEET_APPROVALS_seq"      check (seq between 1 and 10),
  constraint "chk_TIMESHEET_APPROVALS_cycle_no" check (cycle_no >= 1),
  constraint "chk_TIMESHEET_APPROVALS_decided" check (
    (status = 'PENDING' and decided_at is null) or
    (status <> 'PENDING' and decided_at is not null)
  )
);

create index if not exists "idx_TIMESHEET_APPROVALS_timesheet_id_cycle_no"
  on public."TIMESHEET_APPROVALS" (timesheet_id, cycle_no);
create unique index if not exists "idx_TIMESHEET_APPROVALS_timesheet_id_seq_cycle_no"
  on public."TIMESHEET_APPROVALS" (timesheet_id, seq, cycle_no);

create table if not exists public."TIMESHEET_EVENTS" (
  id              bigint      generated always as identity primary key,
  timesheet_id    bigint      not null references public."TIMESHEETS"(id) on delete cascade,
  actor_id        bigint      references public."USERS"(id),
  from_seq        smallint,
  to_seq          smallint,
  cycle_no        smallint    not null default 1,
  event_type      varchar(30) not null,
  actor_role_code varchar(30),
  from_status     varchar(20),
  to_status       varchar(20),
  comments        text,
  metadata        jsonb       not null default '{}',
  occurred_at     timestamp   not null default now(),
  constraint "chk_TIMESHEET_EVENTS_event_type" check (
    event_type in (
      'CREATED', 'SUBMITTED', 'STEP_ENTERED', 'APPROVED', 'REJECTED_PREV',
      'REJECTED_CONSULTANT', 'NOTIFIED', 'RECALLED', 'MODIFIED', 'CLOSED', 'PAID'
    )
  )
);

create index if not exists "idx_TIMESHEET_EVENTS_actor_id_occurred_at"
  on public."TIMESHEET_EVENTS" (actor_id, occurred_at);
create index if not exists "idx_TIMESHEET_EVENTS_timesheet_id_occurred_at"
  on public."TIMESHEET_EVENTS" (timesheet_id, occurred_at);

create table if not exists public."APPROVAL_REQUESTS" (
  id              bigint       generated always as identity primary key,
  approval_id     bigint       not null references public."TIMESHEET_APPROVALS"(id) on delete cascade,
  timesheet_id    bigint       not null references public."TIMESHEETS"(id) on delete cascade,
  recipient_email varchar(254) not null,
  token           varchar(64)  not null unique,
  status          varchar(20)  not null default 'PENDING',
  sent_at         timestamp    not null default now(),
  responded_at    timestamp,
  response_note   text,
  raw_payload     jsonb,
  expires_at      timestamp,
  created_at      timestamp    not null default now(),
  constraint "chk_APPROVAL_REQUESTS_status"
    check (status in ('PENDING', 'APPROVED', 'REJECTED', 'EXPIRED'))
);

create index if not exists "idx_APPROVAL_REQUESTS_approval_id"
  on public."APPROVAL_REQUESTS" (approval_id);
create index if not exists "idx_APPROVAL_REQUESTS_status" on public."APPROVAL_REQUESTS" (status);
create index if not exists "idx_APPROVAL_REQUESTS_timesheet_id"
  on public."APPROVAL_REQUESTS" (timesheet_id);

create table if not exists public."APPROVAL_ATTACHMENTS" (
  id           bigint       generated always as identity primary key,
  approval_id  bigint       not null references public."TIMESHEET_APPROVALS"(id) on delete cascade,
  timesheet_id bigint       not null references public."TIMESHEETS"(id) on delete cascade,
  uploaded_by  bigint       not null references public."USERS"(id),
  storage_path varchar(400) not null unique,
  file_name    varchar(255) not null,
  mime_type    varchar(120) not null,
  size_bytes   integer      not null,
  created_at   timestamp    not null default now(),
  constraint "chk_APPROVAL_ATTACHMENTS_size"
    check (size_bytes > 0 and size_bytes <= 10485760)
);

create index if not exists "idx_APPROVAL_ATTACHMENTS_approval_id"
  on public."APPROVAL_ATTACHMENTS" (approval_id);
create index if not exists "idx_APPROVAL_ATTACHMENTS_timesheet_id"
  on public."APPROVAL_ATTACHMENTS" (timesheet_id);

create table if not exists public."TIMESHEET_ATTACHMENTS" (
  id           bigint       generated always as identity primary key,
  timesheet_id bigint       not null references public."TIMESHEETS"(id) on delete cascade,
  uploaded_by  bigint       not null references public."USERS"(id),
  storage_path varchar(400) not null unique,
  file_name    varchar(255) not null,
  mime_type    varchar(120) not null,
  size_bytes   integer      not null,
  created_at   timestamp    not null default now(),
  constraint "chk_TIMESHEET_ATTACHMENTS_size"
    check (size_bytes > 0 and size_bytes <= 10485760)
);

create index if not exists "idx_TIMESHEET_ATTACHMENTS_timesheet_id"
  on public."TIMESHEET_ATTACHMENTS" (timesheet_id);

create table if not exists public."TIMESHEET_PAY" (
  timesheet_id bigint         primary key references public."TIMESHEETS"(id) on delete cascade,
  currency     char(3)        not null,
  hourly_rate  numeric(12, 4) not null,
  minutes      integer        not null,
  amount       numeric(12, 2) not null,
  breakdown    jsonb          not null,
  frozen_at    timestamp      not null default now(),
  constraint "chk_TIMESHEET_PAY_amounts" check (minutes >= 0 and hourly_rate >= 0 and amount >= 0)
);

create table if not exists public."NOTIFICATIONS" (
  id           bigint       generated always as identity primary key,
  user_id      bigint       not null references public."USERS"(id) on delete cascade,
  timesheet_id bigint       references public."TIMESHEETS"(id) on delete cascade,
  kind         varchar(30),
  title        varchar(150) not null,
  body         text,
  is_read      boolean      not null default false,
  created_at   timestamp    not null default now(),
  email_status     varchar(10) not null default 'PENDING',
  email_attempts   smallint    not null default 0,
  email_claimed_at timestamp,
  email_sent_at    timestamp,
  email_error      text,
  dedupe_key       varchar(60),
  constraint "chk_NOTIFICATIONS_kind" check (
    kind is null or
    kind in ('TASK_ASSIGNED', 'REVIEW_REQUESTED', 'APPROVED', 'REJECTED', 'CLOSED', 'REMINDER')
  ),
  constraint "chk_NOTIFICATIONS_email_status"
    check (email_status in ('PENDING', 'SENDING', 'SENT', 'FAILED', 'SKIPPED'))
);

create index if not exists "idx_NOTIFICATIONS_user_id_is_read"
  on public."NOTIFICATIONS" (user_id, is_read);
create index if not exists "idx_NOTIFICATIONS_email_outbox"
  on public."NOTIFICATIONS" (created_at, id)
  where email_status in ('PENDING', 'SENDING', 'FAILED');
create unique index if not exists "idx_NOTIFICATIONS_user_id_kind_dedupe_key"
  on public."NOTIFICATIONS" (user_id, kind, dedupe_key)
  where dedupe_key is not null;

create table if not exists public."PAYMENT_BATCHES" (
  id           bigint         generated always as identity primary key,
  created_by   bigint         not null references public."USERS"(id),
  reference    varchar(40)    not null unique,
  total_amount numeric(14, 2) not null default 0,
  status       varchar(20)    not null default 'OPEN',
  created_at   timestamp      not null default now(),
  confirmed_at timestamp
);

create table if not exists public."PAYMENTS" (
  id           bigint         generated always as identity primary key,
  timesheet_id bigint         not null unique references public."TIMESHEETS"(id),
  batch_id     bigint         references public."PAYMENT_BATCHES"(id) on delete set null,
  scheduled_by bigint         references public."USERS"(id),
  hours        numeric(6, 2)  not null,
  hourly_rate  numeric(10, 2) not null,
  amount       numeric(14, 2) not null,
  currency     char(3)        not null default 'USD',
  status       varchar(20)    not null default 'PENDING',
  scheduled_for date,
  scheduled_at timestamp,
  paid_at      timestamp,
  external_ref varchar(60),
  created_at   timestamp      not null default now(),
  constraint "chk_PAYMENTS_amounts" check (hours >= 0 and hourly_rate >= 0 and amount >= 0)
);

create index if not exists "idx_PAYMENTS_batch_id" on public."PAYMENTS" (batch_id);
create index if not exists "idx_PAYMENTS_status" on public."PAYMENTS" (status);

create table if not exists public."USER_PERMISSIONS" (
  user_id         bigint      not null references public."USERS"(id) on delete cascade,
  permission_code varchar(40) not null,
  granted_by      bigint,
  granted_at      timestamp   not null default now(),
  primary key (user_id, permission_code),
  constraint "chk_USER_PERMISSIONS_permission_code" check (
    permission_code in (
      'TIMESHEETS_SUBMIT', 'TIMESHEETS_APPROVE', 'CATALOG_MANAGE', 'USERS_MANAGE', 'REPORTS_VIEW',
      'PAYROLL_MANAGE'
    )
  )
);

create index if not exists "idx_USER_PERMISSIONS_permission_code"
  on public."USER_PERMISSIONS" (permission_code);

create table if not exists public."HOLIDAYS" (
  id           bigint       generated always as identity primary key,
  country_code char(2)      not null,
  holiday_date date         not null,
  name         varchar(120) not null,
  constraint "chk_HOLIDAYS_country_code" check (country_code ~ '^[A-Z]{2}$')
);

create unique index if not exists "idx_HOLIDAYS_country_code_holiday_date"
  on public."HOLIDAYS" (country_code, holiday_date);

do $$
begin
  if not exists (
    select 1
      from information_schema.columns
     where table_schema = 'public'
       and table_name = 'TIMESHEET_DAYS'
       and column_name = 'holiday_worked'
  ) then
    alter table public."TIMESHEET_DAYS"
      add column holiday_worked boolean not null default false;

    update public."TIMESHEET_DAYS" d
       set holiday_worked = true
      from public."TIMESHEETS" t
      join public."PROJECT_ASSIGNMENTS" pa on pa.id = t.assignment_id
      join public."HOLIDAYS" h on h.country_code = pa.country_code
     where t.id = d.timesheet_id
       and h.holiday_date = d.work_date;
  end if;
end;
$$;

alter table public."TIMESHEET_ACTIVITIES"
  add column if not exists holiday_rest boolean not null default false;

create table if not exists public."PAYROLL_COUNTRY_RULES" (
  country_code                 char(2)       primary key,
  overtime_multiplier          numeric(4, 2) not null default 2,
  overtime_triple_multiplier   numeric(4, 2) not null default 3,
  weekly_double_overtime_hours numeric(5, 2),
  holiday_multiplier           numeric(4, 2) not null default 2,
  sunday_multiplier            numeric(4, 2) not null default 1,
  updated_by                   bigint,
  updated_at                   timestamp     not null default now(),
  constraint "chk_PAYROLL_COUNTRY_RULES_country_code" check (country_code ~ '^[A-Z]{2}$'),
  constraint "chk_PAYROLL_COUNTRY_RULES_values" check (
    overtime_multiplier between 1 and 10 and
    overtime_triple_multiplier between 1 and 10 and
    holiday_multiplier between 1 and 10 and
    sunday_multiplier between 1 and 10 and
    (weekly_double_overtime_hours is null or weekly_double_overtime_hours between 0 and 168)
  )
);

create table if not exists public."PAYROLL_WEEKLY_HOURS" (
  id             bigint        generated always as identity primary key,
  country_code   char(2)       not null,
  effective_from date          not null,
  weekly_hours   numeric(5, 2) not null,
  created_by     bigint        references public."USERS"(id) on delete set null,
  created_at     timestamp     not null default now(),
  constraint "chk_PAYROLL_WEEKLY_HOURS_country_code" check (country_code ~ '^[A-Z]{2}$'),
  constraint "chk_PAYROLL_WEEKLY_HOURS_weekly_hours" check (weekly_hours between 1 and 168)
);

create unique index if not exists "idx_PAYROLL_WEEKLY_HOURS_country_code_effective_from"
  on public."PAYROLL_WEEKLY_HOURS" (country_code, effective_from);

create table if not exists public."PAYROLL_LEGAL_WEEKLY_HOURS" (
  country_code   char(2)       not null,
  effective_from date          not null,
  weekly_hours   numeric(5, 2) not null,
  primary key (country_code, effective_from),
  constraint "chk_PAYROLL_LEGAL_WEEKLY_HOURS_country_code" check (country_code ~ '^[A-Z]{2}$'),
  constraint "chk_PAYROLL_LEGAL_WEEKLY_HOURS_weekly_hours" check (weekly_hours between 1 and 168)
);

create or replace function public.fn_set_updated_at() returns trigger
language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists "trg_TIMESHEETS_updated_at" on public."TIMESHEETS";
create trigger "trg_TIMESHEETS_updated_at"
  before update on public."TIMESHEETS"
  for each row execute function public.fn_set_updated_at();

create or replace function public.fn_recalc_day_hours() returns trigger
language plpgsql as $$
declare
  day_ids bigint[];
begin
  if tg_op = 'INSERT' then
    day_ids := array[new.day_id];
  elsif tg_op = 'DELETE' then
    day_ids := array[old.day_id];
  else
    day_ids := array[old.day_id, new.day_id];
  end if;

  update public."TIMESHEET_DAYS" d
     set total_hours = coalesce(
       (select sum(a.hours) from public."TIMESHEET_ACTIVITIES" a where a.day_id = d.id), 0
     )
   where d.id = any(day_ids);

  return null;
end;
$$;

drop trigger if exists "trg_TIMESHEET_ACTIVITIES_recalc_day" on public."TIMESHEET_ACTIVITIES";
create trigger "trg_TIMESHEET_ACTIVITIES_recalc_day"
  after insert or update or delete on public."TIMESHEET_ACTIVITIES"
  for each row execute function public.fn_recalc_day_hours();

create or replace function public.fn_recalc_timesheet_hours() returns trigger
language plpgsql as $$
declare
  timesheet_ids bigint[];
begin
  if tg_op = 'INSERT' then
    timesheet_ids := array[new.timesheet_id];
  elsif tg_op = 'DELETE' then
    timesheet_ids := array[old.timesheet_id];
  else
    timesheet_ids := array[old.timesheet_id, new.timesheet_id];
  end if;

  update public."TIMESHEETS" t
     set total_hours = coalesce(
       (select sum(d.total_hours) from public."TIMESHEET_DAYS" d where d.timesheet_id = t.id), 0
     )
   where t.id = any(timesheet_ids);

  return null;
end;
$$;

drop trigger if exists "trg_TIMESHEET_DAYS_recalc_timesheet" on public."TIMESHEET_DAYS";
create trigger "trg_TIMESHEET_DAYS_recalc_timesheet"
  after insert or update or delete on public."TIMESHEET_DAYS"
  for each row execute function public.fn_recalc_timesheet_hours();

create or replace function public.fn_create_user_with_assignments(
  p_user        jsonb,
  p_assignments jsonb
) returns bigint
language plpgsql
as $$
declare
  v_user_id    bigint;
  v_assignment jsonb;
begin
  insert into public."USERS" (
    role_id, full_name, user_name, email, password_hash, job_title,
    is_active, must_change_password
  ) values (
    (p_user ->> 'roleId')::bigint,
    p_user ->> 'fullName',
    p_user ->> 'userName',
    p_user ->> 'email',
    p_user ->> 'passwordHash',
    p_user ->> 'jobTitle',
    coalesce((p_user ->> 'isActive')::boolean, true),
    coalesce((p_user ->> 'mustChangePassword')::boolean, true)
  )
  returning id into v_user_id;

  insert into public."USER_PERMISSIONS" (user_id, permission_code, granted_by)
  select distinct v_user_id, code, (p_user ->> 'createdBy')::bigint
    from jsonb_array_elements_text(coalesce(p_user -> 'permissions', '[]'::jsonb)) as code;

  for v_assignment in select * from jsonb_array_elements(coalesce(p_assignments, '[]'::jsonb))
  loop
    if not exists (
      select 1 from public."PROJECTS" where id = (v_assignment ->> 'projectId')::bigint
    ) then
      raise exception 'PROJECT_NOT_FOUND:%', v_assignment ->> 'projectId';
    end if;

    insert into public."PROJECT_ASSIGNMENTS"
      (project_id, consultant_id, pay_rate, currency, rate_period, start_date, end_date, is_active,
       assignment_code, contract_type, country_code, hours_divisor, daily_hours,
       overtime_multiplier, holiday_multiplier)
    values (
      (v_assignment ->> 'projectId')::bigint,
      v_user_id,
      (v_assignment ->> 'payRate')::numeric,
      coalesce(v_assignment ->> 'currency', 'USD'),
      coalesce(v_assignment ->> 'ratePeriod', 'MONTH'),
      (v_assignment ->> 'startDate')::date,
      (v_assignment ->> 'endDate')::date,
      true,
      v_assignment ->> 'assignmentCode',
      coalesce(v_assignment ->> 'contractType', 'CONTRACTOR'),
      coalesce(v_assignment ->> 'countryCode', 'MX'),
      coalesce((v_assignment ->> 'hoursDivisor')::numeric, 240),
      coalesce((v_assignment ->> 'dailyHours')::numeric, 8),
      coalesce((v_assignment ->> 'overtimeMultiplier')::numeric, 2),
      coalesce((v_assignment ->> 'holidayMultiplier')::numeric, 2)
    );
  end loop;

  return v_user_id;
end;
$$;

create or replace function public.fn_replace_user_permissions(
  p_user_id     bigint,
  p_permissions jsonb,
  p_actor_id    bigint
) returns integer
language plpgsql
as $$
declare
  v_total integer;
begin
  if not exists (select 1 from public."USERS" where id = p_user_id) then
    raise exception 'USER_NOT_FOUND';
  end if;

  delete from public."USER_PERMISSIONS"
   where user_id = p_user_id
     and permission_code not in (
       select jsonb_array_elements_text(coalesce(p_permissions, '[]'::jsonb))
     );

  insert into public."USER_PERMISSIONS" (user_id, permission_code, granted_by)
  select p_user_id, code, p_actor_id
    from (
      select distinct jsonb_array_elements_text(coalesce(p_permissions, '[]'::jsonb)) as code
    ) as requested
  on conflict (user_id, permission_code) do nothing;

  select count(*) into v_total from public."USER_PERMISSIONS" where user_id = p_user_id;

  return v_total;
end;
$$;

create or replace function public.fn_notify_project_assignment() returns trigger
language plpgsql
as $$
begin
  if not new.is_active then
    return new;
  end if;

  insert into public."NOTIFICATIONS" (user_id, kind, title, body, dedupe_key)
  select
    new.consultant_id,
    'TASK_ASSIGNED',
    left('Te asignaron al proyecto ' || p.project_name, 150),
    'Cliente: ' || c.client_name || '. A partir del '
      || to_char(new.start_date, 'DD/MM/YYYY') || '.',
    'assignment:' || new.id
    from public."PROJECTS" p
    join public."CLIENTS" c on c.id = p.client_id
   where p.id = new.project_id
  on conflict (user_id, kind, dedupe_key) where dedupe_key is not null do nothing;

  return new;
end;
$$;

drop trigger if exists "trg_PROJECT_ASSIGNMENTS_notify" on public."PROJECT_ASSIGNMENTS";
create trigger "trg_PROJECT_ASSIGNMENTS_notify"
  after insert on public."PROJECT_ASSIGNMENTS"
  for each row execute function public.fn_notify_project_assignment();

create or replace function public.fn_create_timesheet_reminders(
  p_week_start date
) returns integer
language plpgsql
as $$
declare
  v_created integer;
begin
  if extract(isodow from p_week_start) <> 1 then
    raise exception 'WEEK_START_NOT_MONDAY';
  end if;

  insert into public."NOTIFICATIONS" (user_id, kind, title, body, dedupe_key)
  select
    a.consultant_id,
    'REMINDER',
    'Tienes horas pendientes de enviar',
    'Semana del ' || to_char(p_week_start, 'DD/MM/YYYY')
      || ' al ' || to_char(p_week_start + 6, 'DD/MM/YYYY') || ': '
      || string_agg(distinct p.project_name, ', ') || '.',
    'week:' || to_char(p_week_start, 'YYYY-MM-DD')
    from public."PROJECT_ASSIGNMENTS" a
    join public."USERS" u    on u.id = a.consultant_id and u.is_active
    join public."ROLES" r    on r.id = u.role_id and r.code <> 'ADMIN'
    join public."PROJECTS" p on p.id = a.project_id and p.status = 'ACTIVE'
    left join public."TIMESHEETS" t
      on t.assignment_id = a.id and t.week_start_date = p_week_start
   where a.is_active
     and a.start_date <= p_week_start + 6
     and (a.end_date is null or a.end_date >= p_week_start)
     and (t.id is null or t.status in ('DRAFT', 'REJECTED'))
   group by a.consultant_id
  on conflict (user_id, kind, dedupe_key) where dedupe_key is not null do nothing;

  get diagnostics v_created = row_count;

  return v_created;
end;
$$;

create or replace function public.fn_claim_notification_emails(
  p_timesheet_id  bigint  default null,
  p_user_id       bigint  default null,
  p_limit         integer default 25,
  p_max_attempts  integer default 5,
  p_stale_minutes integer default 10,
  p_max_age_days  integer default 7
) returns jsonb
language plpgsql
as $$
declare
  v_claimed jsonb;
begin
  with candidates as (
    select n.id
      from public."NOTIFICATIONS" n
     where (p_timesheet_id is null or n.timesheet_id = p_timesheet_id)
       and (p_user_id is null or n.user_id = p_user_id)
       and n.email_attempts < p_max_attempts
       and n.created_at > now() - make_interval(days => p_max_age_days)
       and (
         n.email_status = 'PENDING' or
         (n.email_status in ('SENDING', 'FAILED')
            and n.email_claimed_at < now() - make_interval(mins => p_stale_minutes))
       )
     order by n.created_at, n.id
     limit p_limit
     for update skip locked
  ),
  claimed as (
    update public."NOTIFICATIONS" n
       set email_status     = 'SENDING',
           email_claimed_at = now(),
           email_attempts   = n.email_attempts + 1
      from candidates
     where n.id = candidates.id
    returning n.id, n.user_id, n.timesheet_id, n.kind, n.title, n.body, n.dedupe_key, n.created_at
  )
  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', claimed.id,
        'kind', claimed.kind,
        'title', claimed.title,
        'body', claimed.body,
        'timesheetId', claimed.timesheet_id,
        'recipientEmail', u.email,
        'recipientName', u.full_name,
        'recipientActive', u.is_active and u.has_password,
        'recipientLocale', u.locale,
        'submissionCode', t.submission_code,
        'weekStart', coalesce(t.week_start_date, reminder.week_start),
        'weekEnd', coalesce(t.week_end_date, reminder.week_start + 6),
        'totalHours', t.total_hours,
        'consultantName', consultant.full_name,
        'projectName', coalesce(p.project_name, assigned.project_name),
        'clientName', coalesce(c.client_name, assigned.client_name),
        'companyName', coalesce(co.trade_name, assigned.company_name),
        'startDate', assigned.start_date,
        'projectNames', reminder.project_names,
        'comments', rejection.comments
      )
      order by claimed.id
    ),
    '[]'::jsonb
  )
    into v_claimed
    from claimed
    join public."USERS" u on u.id = claimed.user_id
    left join public."TIMESHEETS" t           on t.id = claimed.timesheet_id
    left join public."PROJECT_ASSIGNMENTS" a  on a.id = t.assignment_id
    left join public."USERS" consultant       on consultant.id = a.consultant_id
    left join public."PROJECTS" p             on p.id = a.project_id
    left join public."CLIENTS" c              on c.id = p.client_id
    left join public."COMPANIES" co           on co.id = c.company_id
    left join lateral (
      select ap.project_name, ac.client_name, aco.trade_name as company_name, aa.start_date
        from public."PROJECT_ASSIGNMENTS" aa
        join public."PROJECTS" ap   on ap.id = aa.project_id
        join public."CLIENTS" ac    on ac.id = ap.client_id
        join public."COMPANIES" aco on aco.id = ac.company_id
       where split_part(claimed.dedupe_key, ':', 1) = 'assignment'
         and aa.id::text = split_part(claimed.dedupe_key, ':', 2)
    ) assigned on true
    left join lateral (
      select week.start as week_start,
             (select jsonb_agg(distinct rp.project_name order by rp.project_name)
                from public."PROJECT_ASSIGNMENTS" ra
                join public."PROJECTS" rp on rp.id = ra.project_id and rp.status = 'ACTIVE'
                left join public."TIMESHEETS" rt
                  on rt.assignment_id = ra.id and rt.week_start_date = week.start
               where ra.consultant_id = claimed.user_id
                 and ra.is_active
                 and ra.start_date <= week.start + 6
                 and (ra.end_date is null or ra.end_date >= week.start)
                 and (rt.id is null or rt.status in ('DRAFT', 'REJECTED'))) as project_names
        from (
          select case when split_part(claimed.dedupe_key, ':', 1) = 'week'
                      then split_part(claimed.dedupe_key, ':', 2)::date end as start
        ) week
       where week.start is not null
    ) reminder on true
    left join lateral (
      select e.comments
        from public."TIMESHEET_EVENTS" e
       where claimed.kind = 'REJECTED'
         and e.timesheet_id = claimed.timesheet_id
         and e.event_type = 'REJECTED_CONSULTANT'
         and e.occurred_at <= claimed.created_at
       order by e.occurred_at desc, e.id desc
       limit 1
    ) rejection on true;

  return v_claimed;
end;
$$;

create or replace function public.fn_replace_project_approval_steps(
  p_project_id bigint,
  p_steps      jsonb
) returns integer
language plpgsql
as $$
declare
  v_step    jsonb;
  v_role_id bigint;
  v_count   integer;
  v_total   integer := 0;
  v_before  jsonb;
  v_after   jsonb;
begin
  if not exists (select 1 from public."PROJECTS" where id = p_project_id) then
    raise exception 'PROJECT_NOT_FOUND';
  end if;

  v_before := public.fn_opt_log_approval_flow(p_project_id);

  v_count := jsonb_array_length(coalesce(p_steps, '[]'::jsonb));

  if v_count < 2 then
    raise exception 'APPROVAL_STEPS_MIN:%', v_count;
  end if;

  if v_count > 10 then
    raise exception 'APPROVAL_STEPS_MAX:%', v_count;
  end if;

  delete from public."PROJECT_APPROVAL_STEPS" where project_id = p_project_id;

  for v_step in select * from jsonb_array_elements(p_steps)
  loop
    v_role_id := null;

    if v_step ->> 'approverType' = 'ROLE' then
      select id into v_role_id from public."ROLES" where code = v_step ->> 'roleCode';

      if v_role_id is null then
        raise exception 'ROLE_NOT_FOUND:%', v_step ->> 'roleCode';
      end if;
    end if;

    insert into public."PROJECT_APPROVAL_STEPS"
      (project_id, seq, approver_type, user_id, role_id, client_id,
       approver_email, approver_name, is_active)
    values (
      p_project_id,
      (v_step ->> 'seq')::smallint,
      v_step ->> 'approverType',
      case when v_step ->> 'approverType' = 'USER' then (v_step ->> 'userId')::bigint end,
      v_role_id,
      case when v_step ->> 'approverType' = 'CLIENT_EMAIL' then (v_step ->> 'clientId')::bigint end,
      case
        when v_step ->> 'approverType' = 'CLIENT_EMAIL' then lower(v_step ->> 'approverEmail')
      end,
      nullif(v_step ->> 'approverName', ''),
      true
    );

    v_total := v_total + 1;
  end loop;

  v_after := public.fn_opt_log_approval_flow(p_project_id);

  if v_before is distinct from v_after then
    perform public.fn_opt_log_write(jsonb_build_object(
      'category', 'CATALOG',
      'action', 'APPROVAL_FLOW_UPDATED',
      'entityType', 'PROJECT',
      'entityId', p_project_id,
      'entityLabel', (select project_name from public."PROJECTS" where id = p_project_id),
      'projectId', p_project_id,
      'changes', jsonb_build_object('approval_flow', jsonb_build_object('from', v_before, 'to', v_after))
    ));
  end if;

  return v_total;
end;
$$;

create or replace function public.fn_close_project(
  p_project_id      bigint,
  p_effective_date  date,
  p_actor_id        bigint
) returns jsonb
language plpgsql
as $$
declare
  v_project    public."PROJECTS";
  v_open       integer;
  v_stranded   integer;
  v_closed     integer;
begin
  select * into v_project
    from public."PROJECTS"
   where id = p_project_id
     for update;

  if not found then
    raise exception 'PROJECT_NOT_FOUND';
  end if;

  if v_project.status = 'CLOSED' then
    raise exception 'PROJECT_ALREADY_CLOSED:%', v_project.end_date;
  end if;

  if v_project.start_date is not null and p_effective_date < v_project.start_date then
    raise exception 'CLOSE_DATE_BEFORE_START:%', v_project.start_date;
  end if;

  select count(*)
    into v_open
    from public."TIMESHEETS" t
    join public."PROJECT_ASSIGNMENTS" a on a.id = t.assignment_id
   where a.project_id = p_project_id
     and t.status in ('SUBMITTED', 'IN_REVIEW')
     and t.week_start_date > p_effective_date;

  if v_open > 0 then
    raise exception 'PROJECT_HAS_OPEN_TIMESHEETS:%', v_open;
  end if;

  select count(*)
    into v_stranded
    from public."TIMESHEETS" t
    join public."PROJECT_ASSIGNMENTS" a on a.id = t.assignment_id
   where a.project_id = p_project_id
     and t.status in ('DRAFT', 'REJECTED')
     and t.week_start_date > p_effective_date;

  update public."PROJECT_ASSIGNMENTS"
     set end_date  = p_effective_date,
         is_active = false
   where project_id = p_project_id
     and (end_date is null or end_date > p_effective_date);

  get diagnostics v_closed = row_count;

  update public."PROJECTS"
     set status    = 'CLOSED',
         end_date  = p_effective_date,
         closed_at = now(),
         closed_by = p_actor_id
   where id = p_project_id;

  return jsonb_build_object(
    'projectId', p_project_id,
    'effectiveDate', p_effective_date,
    'closedAssignments', v_closed,
    'strandedTimesheets', v_stranded
  );
end;
$$;

create or replace function public.fn_reopen_project(
  p_project_id bigint
) returns jsonb
language plpgsql
as $$
declare
  v_project public."PROJECTS";
begin
  select * into v_project
    from public."PROJECTS"
   where id = p_project_id
     for update;

  if not found then
    raise exception 'PROJECT_NOT_FOUND';
  end if;

  if v_project.status <> 'CLOSED' then
    raise exception 'PROJECT_NOT_CLOSED';
  end if;

  update public."PROJECTS"
     set status    = 'ACTIVE',
         end_date  = null,
         closed_at = null,
         closed_by = null
   where id = p_project_id;

  return jsonb_build_object('projectId', p_project_id, 'previousEndDate', v_project.end_date);
end;
$$;

create or replace function public.fn_save_timesheet_draft(
  p_assignment_id bigint,
  p_week_start    date,
  p_actor_id      bigint,
  p_actor_role_code varchar,
  p_days          jsonb
) returns bigint
language plpgsql
as $$
declare
  v_timesheet_id bigint;
  v_status       varchar(20);
  v_created      boolean := false;
  v_day          jsonb;
  v_day_id       bigint;
begin
  select id, status
    into v_timesheet_id, v_status
    from public."TIMESHEETS"
   where assignment_id = p_assignment_id
     and week_start_date = p_week_start
     for update;

  if not found then
    insert into public."TIMESHEETS" (assignment_id, week_start_date, week_end_date, status)
    values (p_assignment_id, p_week_start, p_week_start + 6, 'DRAFT')
    returning id, status into v_timesheet_id, v_status;

    v_created := true;
  elsif v_status not in ('DRAFT', 'REJECTED') then
    raise exception 'TIMESHEET_LOCKED:%', v_status;
  end if;

  delete from public."TIMESHEET_DAYS" where timesheet_id = v_timesheet_id;

  for v_day in select * from jsonb_array_elements(coalesce(p_days, '[]'::jsonb))
  loop
    insert into public."TIMESHEET_DAYS" (timesheet_id, work_date, note, holiday_worked)
    values (
      v_timesheet_id,
      (v_day ->> 'workDate')::date,
      nullif(v_day ->> 'note', ''),
      coalesce((v_day ->> 'holidayWorked')::boolean, false)
    )
    returning id into v_day_id;

    insert into public."TIMESHEET_ACTIVITIES" (day_id, line_no, hours, activity, holiday_rest)
    select
      v_day_id,
      line_no::smallint,
      (activity ->> 'hours')::numeric,
      activity ->> 'activity',
      coalesce((activity ->> 'holidayRest')::boolean, false)
      from jsonb_array_elements(coalesce(v_day -> 'activities', '[]'::jsonb))
        with ordinality as entries(activity, line_no);
  end loop;

  insert into public."TIMESHEET_EVENTS" (
    timesheet_id, actor_id, cycle_no, event_type, actor_role_code, from_status, to_status
  )
  select
    v_timesheet_id,
    p_actor_id,
    t.cycle_no,
    case when v_created then 'CREATED' else 'MODIFIED' end,
    p_actor_role_code,
    v_status,
    t.status
    from public."TIMESHEETS" t
   where t.id = v_timesheet_id;

  return v_timesheet_id;
end;
$$;

create or replace function public.fn_route_current_step(
  p_timesheet_id    bigint,
  p_actor_id        bigint,
  p_actor_role_code varchar
) returns jsonb
language plpgsql
as $$
declare
  c_email_ttl_days constant integer := 14;
  v_timesheet  public."TIMESHEETS";
  v_current    public."TIMESHEET_APPROVALS";
  v_context    record;
  v_recipients integer := 0;
  v_in_app     integer := 0;
  v_email_reqs jsonb   := '[]'::jsonb;
begin
  select * into v_timesheet
    from public."TIMESHEETS"
   where id = p_timesheet_id;

  if not found then
    raise exception 'TIMESHEET_NOT_FOUND';
  end if;

  select * into v_current
    from public."TIMESHEET_APPROVALS"
   where timesheet_id = v_timesheet.id
     and cycle_no = v_timesheet.cycle_no
     and seq = v_timesheet.current_seq;

  if not found then
    raise exception 'APPROVAL_STEP_NOT_FOUND';
  end if;

  select u.full_name as consultant_name, p.project_name, c.client_name
    into v_context
    from public."PROJECT_ASSIGNMENTS" a
    join public."USERS" u    on u.id = a.consultant_id
    join public."PROJECTS" p on p.id = a.project_id
    join public."CLIENTS" c  on c.id = p.client_id
   where a.id = v_timesheet.assignment_id;

  if v_current.approver_type = 'CLIENT_EMAIL' then
    v_recipients := case when v_current.approver_email is null then 0 else 1 end;
  else
    select count(*)
      into v_recipients
      from public."USERS" u
     where u.is_active
       and (
         (v_current.approver_type = 'USER' and u.id = v_current.approver_id) or
         (v_current.approver_type = 'ROLE' and u.role_id = (
            select r.id from public."ROLES" r where r.code = v_current.approver_role_code
          ))
       );
  end if;

  if v_recipients = 0 then
    raise exception 'NO_APPROVER_AVAILABLE:%', v_current.seq;
  end if;

  insert into public."NOTIFICATIONS" (user_id, timesheet_id, kind, title, body)
  select
    u.id,
    v_timesheet.id,
    'REVIEW_REQUESTED',
    'Timesheet ' || v_timesheet.submission_code || ' pendiente de tu revision',
    'Semana del ' || to_char(v_timesheet.week_start_date, 'DD/MM/YYYY')
      || ' con ' || trim(trailing '.' from trim(to_char(v_timesheet.total_hours, 'FM9990.99')))
      || ' horas.'
    from public."USERS" u
   where u.is_active
     and (
       (v_current.approver_type = 'USER' and u.id = v_current.approver_id) or
       (v_current.approver_type = 'ROLE' and u.role_id = (
          select r.id from public."ROLES" r where r.code = v_current.approver_role_code
        ))
     );

  get diagnostics v_in_app = row_count;

  if v_current.approver_type = 'CLIENT_EMAIL' then
    with created_request as (
      insert into public."APPROVAL_REQUESTS" (
        approval_id, timesheet_id, recipient_email, token, status, expires_at
      )
      values (
        v_current.id,
        v_timesheet.id,
        v_current.approver_email,
        replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''),
        'PENDING',
        now() + make_interval(days => c_email_ttl_days)
      )
      returning id, approval_id, recipient_email, token, expires_at
    )
    select coalesce(
      jsonb_agg(
        jsonb_build_object(
          'requestId', created_request.id,
          'approvalId', created_request.approval_id,
          'timesheetId', v_timesheet.id,
          'recipientEmail', created_request.recipient_email,
          'recipientName', v_current.approver_name,
          'token', created_request.token,
          'expiresAt', created_request.expires_at,
          'submissionCode', v_timesheet.submission_code,
          'consultantName', v_context.consultant_name,
          'clientName', v_context.client_name,
          'projectName', v_context.project_name,
          'weekStart', v_timesheet.week_start_date,
          'weekEnd', v_timesheet.week_end_date,
          'totalHours', v_timesheet.total_hours
        )
      ),
      '[]'::jsonb
    )
      into v_email_reqs
      from created_request;
  end if;

  insert into public."TIMESHEET_EVENTS" (
    timesheet_id, actor_id, from_seq, to_seq, cycle_no, event_type,
    actor_role_code, from_status, to_status, metadata
  )
  values (
    v_timesheet.id, p_actor_id, null, v_current.seq, v_timesheet.cycle_no, 'NOTIFIED',
    p_actor_role_code, v_timesheet.status, v_timesheet.status,
    jsonb_build_object(
      'seq', v_current.seq,
      'approvalId', v_current.id,
      'approverType', v_current.approver_type,
      'inAppRecipients', v_in_app,
      'emailRecipients', jsonb_array_length(v_email_reqs)
    )
  );

  return jsonb_build_object(
    'route', jsonb_build_object(
      'approvalId', v_current.id,
      'stepId', v_current.step_id,
      'seq', v_current.seq,
      'approverType', v_current.approver_type,
      'approverId', v_current.approver_id,
      'approverRoleCode', v_current.approver_role_code,
      'approverEmail', v_current.approver_email,
      'approverName', v_current.approver_name
    ),
    'notifications', jsonb_build_object(
      'inApp', v_in_app,
      'email', jsonb_array_length(v_email_reqs)
    ),
    'emailRequests', v_email_reqs
  );
end;
$$;

create or replace function public.fn_submit_timesheet(
  p_timesheet_id    bigint,
  p_actor_id        bigint,
  p_actor_role_code varchar
) returns jsonb
language plpgsql
as $$
declare
  v_timesheet   public."TIMESHEETS";
  v_first       public."TIMESHEET_APPROVALS";
  v_project_id  bigint;
  v_cycle_no    smallint;
  v_step_count  integer;
  v_code        varchar(30);
  v_from_status varchar(20);
  v_routing     jsonb;
begin
  select * into v_timesheet
    from public."TIMESHEETS"
   where id = p_timesheet_id
     for update;

  if not found then
    raise exception 'TIMESHEET_NOT_FOUND';
  end if;

  if v_timesheet.status not in ('DRAFT', 'REJECTED') then
    raise exception 'TIMESHEET_NOT_SUBMITTABLE:%', v_timesheet.status;
  end if;

  if v_timesheet.total_hours <= 0 then
    raise exception 'TIMESHEET_EMPTY';
  end if;

  select a.project_id
    into v_project_id
    from public."PROJECT_ASSIGNMENTS" a
   where a.id = v_timesheet.assignment_id;

  select count(*)
    into v_step_count
    from public."PROJECT_APPROVAL_STEPS" s
   where s.project_id = v_project_id
     and s.is_active;

  if v_step_count = 0 then
    raise exception 'NO_APPROVAL_WORKFLOW';
  end if;

  if v_step_count < 2 then
    raise exception 'INCOMPLETE_APPROVAL_WORKFLOW:%', v_step_count;
  end if;

  v_from_status := v_timesheet.status;
  v_cycle_no := case
    when v_timesheet.status = 'REJECTED' then (v_timesheet.cycle_no + 1)::smallint
    else v_timesheet.cycle_no
  end;

  delete from public."TIMESHEET_APPROVALS"
   where timesheet_id = v_timesheet.id
     and cycle_no = v_cycle_no;

  insert into public."TIMESHEET_APPROVALS" (
    timesheet_id, step_id, seq, cycle_no, approver_type,
    approver_id, approver_role_code, approver_email, approver_name, status
  )
  select
    v_timesheet.id, s.id, s.seq, v_cycle_no,
    case when cu.id is not null then 'USER' else s.approver_type end,
    coalesce(s.user_id, cu.id),
    r.code,
    case when cu.id is not null then null else s.approver_email end,
    s.approver_name,
    'PENDING'
    from public."PROJECT_APPROVAL_STEPS" s
    left join public."ROLES" r   on r.id = s.role_id
    left join public."CLIENTS" c on c.id = s.client_id and s.approver_type = 'CLIENT_EMAIL'
    left join public."USERS" cu  on cu.id = c.user_id and cu.is_active
   where s.project_id = v_project_id
     and s.is_active
   order by s.seq;

  select * into v_first
    from public."TIMESHEET_APPROVALS"
   where timesheet_id = v_timesheet.id
     and cycle_no = v_cycle_no
   order by seq
   limit 1;

  if not found then
    raise exception 'NO_APPROVAL_WORKFLOW';
  end if;

  v_code := coalesce(
    v_timesheet.submission_code,
    'TS-' || to_char(v_timesheet.week_start_date, 'IYYY"W"IW')
          || '-' || lpad(v_timesheet.id::text, 6, '0')
  );

  update public."TIMESHEETS"
     set status          = 'SUBMITTED',
         current_seq     = v_first.seq,
         cycle_no        = v_cycle_no,
         submission_code = v_code,
         submitted_at    = now()
   where id = v_timesheet.id
   returning * into v_timesheet;

  insert into public."TIMESHEET_EVENTS" (
    timesheet_id, actor_id, from_seq, to_seq, cycle_no, event_type,
    actor_role_code, from_status, to_status, metadata
  )
  values
    (
      v_timesheet.id, p_actor_id, null, v_first.seq, v_cycle_no, 'SUBMITTED',
      p_actor_role_code, v_from_status, 'SUBMITTED',
      jsonb_build_object(
        'submissionCode', v_code,
        'totalHours', v_timesheet.total_hours,
        'cycleNo', v_cycle_no,
        'approvalSteps', v_step_count
      )
    ),
    (
      v_timesheet.id, p_actor_id, null, v_first.seq, v_cycle_no, 'STEP_ENTERED',
      p_actor_role_code, 'SUBMITTED', 'SUBMITTED',
      jsonb_build_object('seq', v_first.seq, 'approvalId', v_first.id)
    );

  update public."APPROVAL_REQUESTS"
     set status = 'EXPIRED'
   where timesheet_id = v_timesheet.id
     and status = 'PENDING';

  v_routing := public.fn_route_current_step(v_timesheet.id, p_actor_id, p_actor_role_code);

  return jsonb_build_object(
    'timesheetId', v_timesheet.id,
    'submissionCode', v_code,
    'cycleNo', v_cycle_no,
    'currentSeq', v_first.seq,
    'totalSteps', v_step_count
  ) || v_routing;
end;
$$;

create or replace function public.fn_approve_external_step(
  p_approval_id     bigint,
  p_actor_id        bigint,
  p_actor_role_code varchar,
  p_comments        text default null
) returns jsonb
language plpgsql
as $$
declare
  v_timesheet    public."TIMESHEETS";
  v_current      public."TIMESHEET_APPROVALS";
  v_manager_id   bigint;
  v_consultant_id bigint;
  v_from_status  varchar(20);
  v_next_seq     smallint;
  v_routing      jsonb := jsonb_build_object(
    'route', null,
    'notifications', jsonb_build_object('inApp', 0, 'email', 0),
    'emailRequests', '[]'::jsonb
  );
begin
  select * into v_current
    from public."TIMESHEET_APPROVALS"
   where id = p_approval_id;

  if not found then
    raise exception 'APPROVAL_STEP_NOT_FOUND';
  end if;

  select * into v_timesheet
    from public."TIMESHEETS"
   where id = v_current.timesheet_id
     for update;

  if not found then
    raise exception 'TIMESHEET_NOT_FOUND';
  end if;

  if v_timesheet.status not in ('SUBMITTED', 'IN_REVIEW') then
    raise exception 'TIMESHEET_NOT_IN_REVIEW:%', v_timesheet.status;
  end if;

  select p.manager_id, a.consultant_id
    into v_manager_id, v_consultant_id
    from public."PROJECT_ASSIGNMENTS" a
    join public."PROJECTS" p on p.id = a.project_id
   where a.id = v_timesheet.assignment_id;

  if p_actor_role_code <> 'ADMIN' and (v_manager_id is null or v_manager_id <> p_actor_id) then
    raise exception 'NOT_PROJECT_MANAGER';
  end if;

  if v_current.approver_type <> 'CLIENT_EMAIL' then
    raise exception 'APPROVAL_STEP_NOT_EXTERNAL:%', v_current.approver_type;
  end if;

  if v_current.cycle_no <> v_timesheet.cycle_no or v_current.seq <> v_timesheet.current_seq then
    raise exception 'APPROVAL_STEP_NOT_CURRENT:%', v_timesheet.current_seq;
  end if;

  if v_current.status <> 'PENDING' then
    raise exception 'APPROVAL_STEP_RESOLVED:%', v_current.status;
  end if;

  v_from_status := v_timesheet.status;

  update public."TIMESHEET_APPROVALS"
     set status       = 'APPROVED',
         decided_at   = now(),
         decided_by   = p_actor_id,
         resolved_via = 'PM_MANUAL',
         comments     = p_comments
   where id = v_current.id;

  update public."APPROVAL_REQUESTS"
     set status        = 'EXPIRED',
         responded_at  = now(),
         response_note = 'Resuelto manualmente por el manager del proyecto'
   where approval_id = v_current.id
     and status = 'PENDING';

  insert into public."TIMESHEET_EVENTS" (
    timesheet_id, actor_id, from_seq, to_seq, cycle_no, event_type,
    actor_role_code, from_status, to_status, comments, metadata
  )
  values (
    v_timesheet.id, p_actor_id, v_current.seq, v_current.seq, v_timesheet.cycle_no, 'APPROVED',
    p_actor_role_code, v_from_status, v_from_status, p_comments,
    jsonb_build_object(
      'approvalId', v_current.id,
      'seq', v_current.seq,
      'resolvedVia', 'PM_MANUAL',
      'onBehalfOf', v_current.approver_email
    )
  );

  select min(seq)
    into v_next_seq
    from public."TIMESHEET_APPROVALS"
   where timesheet_id = v_timesheet.id
     and cycle_no = v_timesheet.cycle_no
     and seq > v_current.seq
     and status in ('PENDING', 'REJECTED_TO_PREVIOUS');

  update public."TIMESHEET_APPROVALS"
     set status       = 'PENDING',
         decided_at   = null,
         decided_by   = null,
         resolved_via = null,
         comments     = null,
         review_no    = review_no + 1
   where timesheet_id = v_timesheet.id
     and cycle_no = v_timesheet.cycle_no
     and seq = v_next_seq
     and status = 'REJECTED_TO_PREVIOUS';

  if v_next_seq is null then
    update public."TIMESHEETS"
       set status = 'APPROVED'
     where id = v_timesheet.id
     returning * into v_timesheet;

    insert into public."NOTIFICATIONS" (user_id, timesheet_id, kind, title, body)
    values (
      v_consultant_id,
      v_timesheet.id,
      'APPROVED',
      'Timesheet ' || v_timesheet.submission_code || ' aprobado',
      'Se completo el flujo de aprobacion de la semana del '
        || to_char(v_timesheet.week_start_date, 'DD/MM/YYYY') || '.'
    );

    insert into public."TIMESHEET_EVENTS" (
      timesheet_id, actor_id, from_seq, to_seq, cycle_no, event_type,
      actor_role_code, from_status, to_status, metadata
    )
    values (
      v_timesheet.id, p_actor_id, v_current.seq, null, v_timesheet.cycle_no, 'APPROVED',
      p_actor_role_code, v_from_status, 'APPROVED',
      jsonb_build_object('completedSeq', v_current.seq)
    );
  else
    update public."TIMESHEETS"
       set status      = 'IN_REVIEW',
           current_seq = v_next_seq
     where id = v_timesheet.id
     returning * into v_timesheet;

    insert into public."TIMESHEET_EVENTS" (
      timesheet_id, actor_id, from_seq, to_seq, cycle_no, event_type,
      actor_role_code, from_status, to_status, metadata
    )
    values (
      v_timesheet.id, p_actor_id, v_current.seq, v_next_seq, v_timesheet.cycle_no, 'STEP_ENTERED',
      p_actor_role_code, v_from_status, 'IN_REVIEW',
      jsonb_build_object('seq', v_next_seq)
    );

    v_routing := public.fn_route_current_step(v_timesheet.id, p_actor_id, p_actor_role_code);
  end if;

  return jsonb_build_object(
    'timesheetId', v_timesheet.id,
    'timesheetStatus', v_timesheet.status,
    'submissionCode', v_timesheet.submission_code,
    'cycleNo', v_timesheet.cycle_no,
    'currentSeq', v_timesheet.current_seq,
    'completed', v_next_seq is null,
    'approved', jsonb_build_object(
      'approvalId', v_current.id,
      'seq', v_current.seq,
      'approverEmail', v_current.approver_email,
      'approverName', v_current.approver_name,
      'resolvedVia', 'PM_MANUAL'
    )
  ) || v_routing;
end;
$$;

create or replace function public.fn_decide_internal_step(
  p_approval_id     bigint,
  p_actor_id        bigint,
  p_actor_role_code varchar,
  p_decision        varchar,
  p_comments        text default null
) returns jsonb
language plpgsql
as $$
declare
  v_timesheet     public."TIMESHEETS";
  v_current       public."TIMESHEET_APPROVALS";
  v_previous      public."TIMESHEET_APPROVALS";
  v_consultant_id bigint;
  v_is_approver   boolean;
  v_from_status   varchar(20);
  v_step_status   varchar(24);
  v_next_seq      smallint;
  v_outcome       varchar(30);
  v_routing       jsonb := jsonb_build_object(
    'route', null,
    'notifications', jsonb_build_object('inApp', 0, 'email', 0),
    'emailRequests', '[]'::jsonb
  );
begin
  if p_decision not in ('APPROVE', 'REJECT_TO_PREVIOUS', 'REJECT_TO_CONSULTANT') then
    raise exception 'UNKNOWN_DECISION:%', p_decision;
  end if;

  select * into v_current
    from public."TIMESHEET_APPROVALS"
   where id = p_approval_id;

  if not found then
    raise exception 'APPROVAL_STEP_NOT_FOUND';
  end if;

  select * into v_timesheet
    from public."TIMESHEETS"
   where id = v_current.timesheet_id
     for update;

  if not found then
    raise exception 'TIMESHEET_NOT_FOUND';
  end if;

  if v_timesheet.status not in ('SUBMITTED', 'IN_REVIEW') then
    raise exception 'TIMESHEET_NOT_IN_REVIEW:%', v_timesheet.status;
  end if;

  if v_current.approver_type = 'CLIENT_EMAIL' then
    raise exception 'APPROVAL_STEP_EXTERNAL:%', v_current.approver_type;
  end if;

  if v_current.cycle_no <> v_timesheet.cycle_no or v_current.seq <> v_timesheet.current_seq then
    raise exception 'APPROVAL_STEP_NOT_CURRENT:%', v_timesheet.current_seq;
  end if;

  if v_current.status <> 'PENDING' then
    raise exception 'APPROVAL_STEP_RESOLVED:%', v_current.status;
  end if;

  select a.consultant_id
    into v_consultant_id
    from public."PROJECT_ASSIGNMENTS" a
   where a.id = v_timesheet.assignment_id;

  v_is_approver :=
    (v_current.approver_type = 'USER' and v_current.approver_id = p_actor_id) or
    (v_current.approver_type = 'ROLE' and v_current.approver_role_code = p_actor_role_code);

  if not v_is_approver and p_actor_role_code <> 'ADMIN' then
    raise exception 'NOT_STEP_APPROVER';
  end if;

  if p_decision <> 'APPROVE' and coalesce(btrim(p_comments), '') = '' then
    raise exception 'COMMENTS_REQUIRED';
  end if;

  v_from_status := v_timesheet.status;
  v_step_status := case p_decision
    when 'APPROVE'            then 'APPROVED'
    when 'REJECT_TO_PREVIOUS' then 'REJECTED_TO_PREVIOUS'
    else                           'REJECTED_TO_CONSULTANT'
  end;

  if p_decision = 'REJECT_TO_PREVIOUS' then
    select * into v_previous
      from public."TIMESHEET_APPROVALS"
     where timesheet_id = v_timesheet.id
       and cycle_no = v_timesheet.cycle_no
       and seq < v_current.seq
     order by seq desc
     limit 1;

    if not found then
      raise exception 'NO_PREVIOUS_STEP:%', v_current.seq;
    end if;
  end if;

  update public."TIMESHEET_APPROVALS"
     set status       = v_step_status,
         decided_at   = now(),
         decided_by   = p_actor_id,
         resolved_via = 'USER_ACTION',
         comments     = p_comments
   where id = v_current.id;

  if p_decision = 'APPROVE' then
    select min(seq)
      into v_next_seq
      from public."TIMESHEET_APPROVALS"
     where timesheet_id = v_timesheet.id
       and cycle_no = v_timesheet.cycle_no
       and seq > v_current.seq
       and status in ('PENDING', 'REJECTED_TO_PREVIOUS');

    update public."TIMESHEET_APPROVALS"
       set status       = 'PENDING',
           decided_at   = null,
           decided_by   = null,
           resolved_via = null,
           comments     = null,
           review_no    = review_no + 1
     where timesheet_id = v_timesheet.id
       and cycle_no = v_timesheet.cycle_no
       and seq = v_next_seq
       and status = 'REJECTED_TO_PREVIOUS';

    insert into public."TIMESHEET_EVENTS" (
      timesheet_id, actor_id, from_seq, to_seq, cycle_no, event_type,
      actor_role_code, from_status, to_status, comments, metadata
    )
    values (
      v_timesheet.id, p_actor_id, v_current.seq, v_current.seq, v_timesheet.cycle_no, 'APPROVED',
      p_actor_role_code, v_from_status, v_from_status, p_comments,
      jsonb_build_object(
        'approvalId', v_current.id,
        'seq', v_current.seq,
        'resolvedVia', 'USER_ACTION',
        'approverType', v_current.approver_type
      )
    );

    if v_next_seq is null then
      v_outcome := 'COMPLETED';

      update public."TIMESHEETS"
         set status = 'APPROVED'
       where id = v_timesheet.id
       returning * into v_timesheet;

      insert into public."NOTIFICATIONS" (user_id, timesheet_id, kind, title, body)
      values (
        v_consultant_id,
        v_timesheet.id,
        'APPROVED',
        'Timesheet ' || v_timesheet.submission_code || ' aprobado',
        'Se completo el flujo de aprobacion de la semana del '
          || to_char(v_timesheet.week_start_date, 'DD/MM/YYYY') || '.'
      );

      insert into public."TIMESHEET_EVENTS" (
        timesheet_id, actor_id, from_seq, to_seq, cycle_no, event_type,
        actor_role_code, from_status, to_status, metadata
      )
      values (
        v_timesheet.id, p_actor_id, v_current.seq, null, v_timesheet.cycle_no, 'APPROVED',
        p_actor_role_code, v_from_status, 'APPROVED',
        jsonb_build_object('completedSeq', v_current.seq)
      );
    else
      v_outcome := 'ADVANCED';

      update public."TIMESHEETS"
         set status      = 'IN_REVIEW',
             current_seq = v_next_seq
       where id = v_timesheet.id
       returning * into v_timesheet;

      insert into public."TIMESHEET_EVENTS" (
        timesheet_id, actor_id, from_seq, to_seq, cycle_no, event_type,
        actor_role_code, from_status, to_status, metadata
      )
      values (
        v_timesheet.id, p_actor_id, v_current.seq, v_next_seq, v_timesheet.cycle_no, 'STEP_ENTERED',
        p_actor_role_code, v_from_status, 'IN_REVIEW',
        jsonb_build_object('seq', v_next_seq)
      );

      v_routing := public.fn_route_current_step(v_timesheet.id, p_actor_id, p_actor_role_code);
    end if;

  elsif p_decision = 'REJECT_TO_PREVIOUS' then
    v_outcome := 'RETURNED_TO_PREVIOUS';

    update public."TIMESHEET_APPROVALS"
       set status       = 'PENDING',
           decided_at   = null,
           decided_by   = null,
           resolved_via = null,
           comments     = null,
           review_no    = review_no + 1
     where id = v_previous.id;

    update public."TIMESHEETS"
       set status      = 'IN_REVIEW',
           current_seq = v_previous.seq
     where id = v_timesheet.id
     returning * into v_timesheet;

    insert into public."TIMESHEET_EVENTS" (
      timesheet_id, actor_id, from_seq, to_seq, cycle_no, event_type,
      actor_role_code, from_status, to_status, comments, metadata
    )
    values (
      v_timesheet.id, p_actor_id, v_current.seq, v_previous.seq, v_timesheet.cycle_no,
      'REJECTED_PREV', p_actor_role_code, v_from_status, 'IN_REVIEW', p_comments,
      jsonb_build_object(
        'approvalId', v_current.id,
        'returnedToSeq', v_previous.seq,
        'returnedToApprovalId', v_previous.id,
        'reviewNo', v_previous.review_no + 1
      )
    );

    v_routing := public.fn_route_current_step(v_timesheet.id, p_actor_id, p_actor_role_code);

  else
    v_outcome := 'RETURNED_TO_CONSULTANT';

    update public."TIMESHEETS"
       set status      = 'REJECTED',
           current_seq = null
     where id = v_timesheet.id
     returning * into v_timesheet;

    update public."APPROVAL_REQUESTS"
       set status        = 'EXPIRED',
           responded_at  = now(),
           response_note = 'El timesheet regreso al consultor'
     where timesheet_id = v_timesheet.id
       and status = 'PENDING';

    insert into public."NOTIFICATIONS" (user_id, timesheet_id, kind, title, body)
    values (
      v_consultant_id,
      v_timesheet.id,
      'REJECTED',
      'Timesheet ' || v_timesheet.submission_code || ' devuelto',
      'La semana del ' || to_char(v_timesheet.week_start_date, 'DD/MM/YYYY')
        || ' necesita correcciones: ' || p_comments
    );

    insert into public."TIMESHEET_EVENTS" (
      timesheet_id, actor_id, from_seq, to_seq, cycle_no, event_type,
      actor_role_code, from_status, to_status, comments, metadata
    )
    values (
      v_timesheet.id, p_actor_id, v_current.seq, null, v_timesheet.cycle_no,
      'REJECTED_CONSULTANT', p_actor_role_code, v_from_status, 'REJECTED', p_comments,
      jsonb_build_object('approvalId', v_current.id, 'seq', v_current.seq)
    );
  end if;

  return jsonb_build_object(
    'timesheetId', v_timesheet.id,
    'timesheetStatus', v_timesheet.status,
    'submissionCode', v_timesheet.submission_code,
    'cycleNo', v_timesheet.cycle_no,
    'currentSeq', v_timesheet.current_seq,
    'outcome', v_outcome,
    'decided', jsonb_build_object(
      'approvalId', v_current.id,
      'seq', v_current.seq,
      'status', v_step_status,
      'approverType', v_current.approver_type,
      'resolvedVia', 'USER_ACTION'
    )
  ) || v_routing;
end;
$$;

create or replace function public.fn_pending_approvals(
  p_user_id   bigint,
  p_role_code varchar,
  p_limit     integer default 10,
  p_offset    integer default 0
) returns jsonb
language sql
stable
as $$
  with pending as (
    select
      ap.id,
      ap.timesheet_id,
      ap.seq,
      ap.cycle_no,
      ap.approver_type,
      ap.approver_role_code,
      ap.approver_email,
      ap.approver_name,
      (ap.approver_type = 'CLIENT_EMAIL' and p.manager_id = p_user_id) as on_behalf,
      t.submission_code,
      t.status as timesheet_status,
      t.week_start_date,
      t.week_end_date,
      t.total_hours,
      t.submitted_at,
      a.pay_rate,
      a.currency,
      a.assignment_code,
      u.id   as consultant_id,
      u.full_name as consultant_name,
      p.id   as project_id,
      p.project_name,
      p.code as project_code,
      c.id   as client_id,
      c.client_name,
      co.id  as company_id,
      co.trade_name as company_name
      from public."TIMESHEET_APPROVALS" ap
      join public."TIMESHEETS" t           on t.id = ap.timesheet_id
      join public."PROJECT_ASSIGNMENTS" a  on a.id = t.assignment_id
      join public."USERS" u                on u.id = a.consultant_id
      join public."PROJECTS" p             on p.id = a.project_id
      join public."CLIENTS" c              on c.id = p.client_id
      join public."COMPANIES" co           on co.id = c.company_id
     where ap.status = 'PENDING'
       and ap.cycle_no = t.cycle_no
       and ap.seq = t.current_seq
       and t.status in ('SUBMITTED', 'IN_REVIEW')
       and (
         (ap.approver_type = 'USER' and ap.approver_id = p_user_id) or
         (ap.approver_type = 'ROLE' and ap.approver_role_code = p_role_code) or
         (ap.approver_type = 'CLIENT_EMAIL' and p.manager_id = p_user_id)
       )
  )
  select jsonb_build_object(
    'total', (select count(*) from pending),
    'rows', coalesce(
      (
        select jsonb_agg(to_jsonb(page) order by page.submitted_at, page.id)
          from (
            select *
              from pending
             order by submitted_at, id
             limit greatest(coalesce(p_limit, 10), 0)
            offset greatest(coalesce(p_offset, 0), 0)
          ) as page
      ),
      '[]'::jsonb
    )
  );
$$;

create or replace function public.fn_team_scope_ok(
  p_role_code   varchar,
  p_actor_id    bigint,
  p_manager_id  bigint,
  p_timesheet_id bigint,
  p_cycle_no    smallint,
  p_current_seq smallint,
  p_status      varchar
) returns boolean
language sql
stable
as $$
  select
    p_role_code = 'ADMIN'
    or coalesce(p_manager_id = p_actor_id, false)
    or (p_role_code = 'FINANCE' and p_status in ('APPROVED', 'CLOSED', 'PAID'))
    or exists (
      select 1
        from public."TIMESHEET_APPROVALS" ap
       where ap.timesheet_id = p_timesheet_id
         and ap.cycle_no = p_cycle_no
         and (
           ap.approver_id = p_actor_id
           or (ap.approver_type = 'ROLE' and ap.approver_role_code = p_role_code)
         )
    );
$$;

create or replace function public.fn_team_timesheets(
  p_actor_id  bigint,
  p_role_code varchar,
  p_limit     integer default 10,
  p_offset    integer default 0
) returns jsonb
language sql
stable
as $$
  with scoped as (
    select
      t.id,
      t.submission_code,
      t.assignment_id,
      t.week_start_date,
      t.week_end_date,
      t.status,
      t.total_hours,
      t.cycle_no,
      t.current_seq,
      t.submitted_at,
      t.updated_at,
      a.pay_rate,
      a.currency,
      a.assignment_code,
      u.id        as consultant_id,
      u.full_name as consultant_name,
      u.job_title as consultant_job_title,
      r.code      as consultant_role_code,
      p.id        as project_id,
      p.project_name,
      p.code      as project_code,
      c.id        as client_id,
      c.client_name,
      co.id       as company_id,
      co.trade_name as company_name
      from public."TIMESHEETS" t
      join public."PROJECT_ASSIGNMENTS" a on a.id = t.assignment_id
      join public."USERS" u               on u.id = a.consultant_id
      join public."ROLES" r               on r.id = u.role_id
      join public."PROJECTS" p            on p.id = a.project_id
      join public."CLIENTS" c             on c.id = p.client_id
      join public."COMPANIES" co          on co.id = c.company_id
     where t.status <> 'DRAFT'
       and public.fn_team_scope_ok(
             p_role_code, p_actor_id, p.manager_id,
             t.id, t.cycle_no, t.current_seq, t.status
           )
  )
  select jsonb_build_object(
    'total', (select count(*) from scoped),
    'rows', coalesce(
      (
        select jsonb_agg(to_jsonb(page) order by page.week_start_date desc, page.id desc)
          from (
            select *
              from scoped
             order by week_start_date desc, id desc
             limit greatest(coalesce(p_limit, 10), 0)
            offset greatest(coalesce(p_offset, 0), 0)
          ) as page
      ),
      '[]'::jsonb
    )
  );
$$;

create or replace function public.fn_team_summary(
  p_actor_id  bigint,
  p_role_code varchar,
  p_from      date,
  p_to        date
) returns jsonb
language sql
stable
as $$
  with scoped as (
    select t.id, t.status, t.total_hours, t.week_start_date
      from public."TIMESHEETS" t
      join public."PROJECT_ASSIGNMENTS" a on a.id = t.assignment_id
      join public."PROJECTS" p            on p.id = a.project_id
     where t.status <> 'DRAFT'
       and public.fn_team_scope_ok(
             p_role_code, p_actor_id, p.manager_id,
             t.id, t.cycle_no, t.current_seq, t.status
           )
  )
  select jsonb_build_object(
    'monthHours', coalesce(
      (
        select sum(d.total_hours)
          from public."TIMESHEET_DAYS" d
          join scoped s on s.id = d.timesheet_id
         where d.work_date between p_from and p_to
           and s.status <> 'REJECTED'
      ),
      0
    ),
    'approvedCount', (
      select count(*) from scoped where status in ('APPROVED', 'CLOSED', 'PAID')
    ),
    'openCount', (
      select count(*) from scoped where status in ('SUBMITTED', 'IN_REVIEW')
    )
  );
$$;

create or replace function public.fn_delete_user(
  p_user_id  bigint,
  p_actor_id bigint
) returns jsonb
language plpgsql
as $$
declare
  v_user     public."USERS";
  v_blockers jsonb := '{}'::jsonb;
  v_count    integer;
begin
  if p_user_id = p_actor_id then
    raise exception 'SELF_DELETION';
  end if;

  select * into v_user
    from public."USERS"
   where id = p_user_id
     for update;

  if not found then
    raise exception 'USER_NOT_FOUND';
  end if;

  if v_user.is_active then
    raise exception 'USER_STILL_ACTIVE';
  end if;

  select count(*) into v_count
    from public."PROJECT_ASSIGNMENTS" where consultant_id = p_user_id;
  if v_count > 0 then
    v_blockers := v_blockers || jsonb_build_object('assignments', v_count);
  end if;

  select count(*) into v_count
    from public."PROJECTS" where manager_id = p_user_id or closed_by = p_user_id;
  if v_count > 0 then
    v_blockers := v_blockers || jsonb_build_object('projects', v_count);
  end if;

  select count(*) into v_count
    from public."PROJECT_APPROVAL_STEPS" where user_id = p_user_id;
  if v_count > 0 then
    v_blockers := v_blockers || jsonb_build_object('approvalSteps', v_count);
  end if;

  select count(*) into v_count
    from public."TIMESHEET_APPROVALS" where approver_id = p_user_id;
  if v_count > 0 then
    v_blockers := v_blockers || jsonb_build_object('approvals', v_count);
  end if;

  select count(*) into v_count
    from public."TIMESHEET_EVENTS" where actor_id = p_user_id;
  if v_count > 0 then
    v_blockers := v_blockers || jsonb_build_object('events', v_count);
  end if;

  select count(*) into v_count
    from public."APPROVAL_ATTACHMENTS" where uploaded_by = p_user_id;
  if v_count > 0 then
    v_blockers := v_blockers || jsonb_build_object('attachments', v_count);
  end if;

  select count(*) into v_count
    from public."PAYMENT_BATCHES" where created_by = p_user_id;
  if v_count > 0 then
    v_blockers := v_blockers || jsonb_build_object('paymentBatches', v_count);
  end if;

  select count(*) into v_count
    from public."PAYMENTS" where scheduled_by = p_user_id;
  if v_count > 0 then
    v_blockers := v_blockers || jsonb_build_object('payments', v_count);
  end if;

  if v_blockers <> '{}'::jsonb then
    raise exception 'USER_HAS_HISTORY:%', v_blockers::text;
  end if;

  delete from public."NOTIFICATIONS" where user_id = p_user_id;
  delete from public."USERS" where id = p_user_id;

  return jsonb_build_object(
    'userId', p_user_id,
    'userName', v_user.user_name,
    'fullName', v_user.full_name
  );
end;
$$;

create table if not exists public."OPT_LOG" (
  id              bigint       generated always as identity primary key,
  occurred_at     timestamp    not null default clock_timestamp(),
  category        varchar(20)  not null,
  action          varchar(40)  not null,
  entity_type     varchar(30)  not null,
  entity_id       bigint,
  entity_label    varchar(300),
  timesheet_id    bigint,
  timesheet_code  varchar(30),
  project_id      bigint,
  project_name    varchar(150),
  subject_user_id bigint,
  subject_name    varchar(150),
  actor_id        bigint,
  actor_name      varchar(150),
  actor_email     varchar(254),
  actor_role_code varchar(30),
  source          varchar(10)  not null default 'SYSTEM',
  from_status     varchar(30),
  to_status       varchar(30),
  comments        text,
  changes         jsonb        not null default '{}',
  metadata        jsonb        not null default '{}',
  request_id      varchar(128),
  ip_address      varchar(64),
  user_agent      varchar(400),
  constraint "chk_OPT_LOG_category" check (
    category in ('WORKFLOW', 'NOTIFICATION', 'EVIDENCE', 'CATALOG', 'ASSIGNMENT', 'USERS', 'ACCESS', 'PAYROLL')
  ),
  constraint "chk_OPT_LOG_source" check (source in ('USER', 'SYSTEM', 'EXTERNAL'))
);

create index if not exists "idx_OPT_LOG_occurred_at" on public."OPT_LOG" (occurred_at desc, id desc);
create index if not exists "idx_OPT_LOG_timesheet_id_occurred_at"
  on public."OPT_LOG" (timesheet_id, occurred_at) where timesheet_id is not null;
create index if not exists "idx_OPT_LOG_actor_id_occurred_at"
  on public."OPT_LOG" (actor_id, occurred_at) where actor_id is not null;
create index if not exists "idx_OPT_LOG_category_occurred_at" on public."OPT_LOG" (category, occurred_at);
create index if not exists "idx_OPT_LOG_entity_type_entity_id" on public."OPT_LOG" (entity_type, entity_id);
create index if not exists "idx_OPT_LOG_project_id_occurred_at"
  on public."OPT_LOG" (project_id, occurred_at) where project_id is not null;
create index if not exists "idx_OPT_LOG_subject_user_id_occurred_at"
  on public."OPT_LOG" (subject_user_id, occurred_at) where subject_user_id is not null;

create or replace function public.fn_opt_log_immutable() returns trigger
language plpgsql as $$
begin
  raise exception 'OPT_LOG_IMMUTABLE';
end;
$$;

drop trigger if exists "trg_OPT_LOG_immutable" on public."OPT_LOG";
create trigger "trg_OPT_LOG_immutable"
  before update or delete on public."OPT_LOG"
  for each row execute function public.fn_opt_log_immutable();

create or replace function public.fn_opt_log_request() returns jsonb
language plpgsql stable as $$
declare
  v_raw text := current_setting('request.headers', true);
begin
  if v_raw is null or v_raw = '' then
    return '{}'::jsonb;
  end if;

  return v_raw::jsonb;
exception when others then
  return '{}'::jsonb;
end;
$$;

create or replace function public.fn_opt_log_write(p_entry jsonb) returns void
language plpgsql as $$
declare
  v_headers      jsonb  := public.fn_opt_log_request();
  v_header_actor text   := v_headers ->> 'x-audit-actor-id';
  v_actor_id     bigint;
  v_actor_name   varchar(150);
  v_actor_email  varchar(254);
  v_actor_role   varchar(30);
  v_timesheet_id bigint := (p_entry ->> 'timesheetId')::bigint;
  v_code         varchar(30) := p_entry ->> 'timesheetCode';
  v_project_id   bigint := (p_entry ->> 'projectId')::bigint;
  v_project_name varchar(150);
  v_subject_id   bigint := (p_entry ->> 'subjectUserId')::bigint;
  v_subject_name varchar(150) := p_entry ->> 'subjectName';
  v_ts_code      varchar(30);
  v_ts_project   bigint;
  v_ts_subject   bigint;
  v_source       varchar(10);
begin
  v_actor_id := coalesce(
    (p_entry ->> 'actorId')::bigint,
    case when v_header_actor ~ '^[0-9]{1,18}$' then v_header_actor::bigint end,
    (p_entry ->> 'fallbackActorId')::bigint
  );

  if v_timesheet_id is not null then
    select t.submission_code, a.project_id, a.consultant_id
      into v_ts_code, v_ts_project, v_ts_subject
      from public."TIMESHEETS" t
      join public."PROJECT_ASSIGNMENTS" a on a.id = t.assignment_id
     where t.id = v_timesheet_id;

    v_code       := coalesce(v_code, v_ts_code);
    v_project_id := coalesce(v_project_id, v_ts_project);
    v_subject_id := coalesce(v_subject_id, v_ts_subject);
  end if;

  if v_project_id is not null then
    select project_name into v_project_name from public."PROJECTS" where id = v_project_id;
  end if;

  if v_subject_id is not null and v_subject_name is null then
    select full_name into v_subject_name from public."USERS" where id = v_subject_id;
  end if;

  if v_actor_id is not null then
    select u.full_name, u.email, r.code
      into v_actor_name, v_actor_email, v_actor_role
      from public."USERS" u
      left join public."ROLES" r on r.id = u.role_id
     where u.id = v_actor_id;
  end if;

  v_source := case
    when p_entry ->> 'source' = 'EXTERNAL' and v_actor_id is null then 'EXTERNAL'
    when v_actor_id is not null then 'USER'
    else 'SYSTEM'
  end;

  insert into public."OPT_LOG" (
    occurred_at, category, action, entity_type, entity_id, entity_label,
    timesheet_id, timesheet_code, project_id, project_name, subject_user_id, subject_name,
    actor_id, actor_name, actor_email, actor_role_code, source,
    from_status, to_status, comments, changes, metadata,
    request_id, ip_address, user_agent
  ) values (
    coalesce((p_entry ->> 'occurredAt')::timestamp, clock_timestamp()),
    p_entry ->> 'category',
    p_entry ->> 'action',
    p_entry ->> 'entityType',
    (p_entry ->> 'entityId')::bigint,
    left(p_entry ->> 'entityLabel', 300),
    v_timesheet_id,
    v_code,
    v_project_id,
    v_project_name,
    v_subject_id,
    v_subject_name,
    v_actor_id,
    v_actor_name,
    v_actor_email,
    coalesce(p_entry ->> 'actorRoleCode', v_actor_role),
    v_source,
    p_entry ->> 'fromStatus',
    p_entry ->> 'toStatus',
    nullif(p_entry ->> 'comments', ''),
    coalesce(p_entry -> 'changes', '{}'::jsonb),
    jsonb_strip_nulls(coalesce(p_entry -> 'metadata', '{}'::jsonb)),
    left(v_headers ->> 'x-audit-request-id', 128),
    left(v_headers ->> 'x-audit-ip', 64),
    left(v_headers ->> 'x-audit-user-agent', 400)
  );
end;
$$;

create or replace function public.fn_opt_log_diff(
  p_old    jsonb,
  p_new    jsonb,
  p_ignore text[]
) returns jsonb
language sql immutable as $$
  select coalesce(
    jsonb_object_agg(k, jsonb_build_object('from', p_old -> k, 'to', p_new -> k)),
    '{}'::jsonb
  )
    from (
      select distinct jsonb_object_keys(coalesce(p_old, '{}'::jsonb) || coalesce(p_new, '{}'::jsonb)) as k
    ) as keys
   where k <> all(p_ignore)
     and (p_old -> k) is distinct from (p_new -> k)
     and not (p_old is null and (p_new -> k) = 'null'::jsonb)
     and not (p_new is null and (p_old -> k) = 'null'::jsonb);
$$;

create or replace function public.fn_opt_log_resolve(p_changes jsonb) returns jsonb
language plpgsql stable as $$
declare
  v_key    text;
  v_side   text;
  v_id     bigint;
  v_name   text;
  v_result jsonb := p_changes;
begin
  for v_key in select jsonb_object_keys(p_changes)
  loop
    continue when v_key not in (
      'role_id', 'manager_id', 'user_id', 'consultant_id', 'closed_by', 'company_id', 'client_id', 'project_id'
    );

    foreach v_side in array array['from', 'to']
    loop
      v_id := case
        when (p_changes -> v_key ->> v_side) ~ '^[0-9]{1,18}$' then (p_changes -> v_key ->> v_side)::bigint
      end;
      continue when v_id is null;

      v_name := case v_key
        when 'role_id'    then (select code from public."ROLES" where id = v_id)
        when 'company_id' then (select trade_name from public."COMPANIES" where id = v_id)
        when 'client_id'  then (select client_name from public."CLIENTS" where id = v_id)
        when 'project_id' then (select project_name from public."PROJECTS" where id = v_id)
        else (select full_name from public."USERS" where id = v_id)
      end;

      if v_name is not null then
        v_result := jsonb_set(v_result, array[v_key, v_side], to_jsonb(v_name));
      end if;
    end loop;
  end loop;

  return v_result;
end;
$$;

create or replace function public.fn_opt_log_approval_flow(p_project_id bigint) returns jsonb
language sql stable as $$
  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'seq', s.seq,
        'type', s.approver_type,
        'name', case s.approver_type
          when 'USER' then u.full_name
          when 'ROLE' then r.code
          else coalesce(s.approver_name || ' · ', '') || s.approver_email
        end
      )
      order by s.seq
    ),
    '[]'::jsonb
  )
    from public."PROJECT_APPROVAL_STEPS" s
    left join public."USERS" u on u.id = s.user_id
    left join public."ROLES" r on r.id = s.role_id
   where s.project_id = p_project_id
     and s.is_active;
$$;

create or replace function public.fn_opt_log_capture() returns trigger
language plpgsql as $$
declare
  v_old      jsonb := case when tg_op in ('UPDATE', 'DELETE') then to_jsonb(old) end;
  v_new      jsonb := case when tg_op in ('INSERT', 'UPDATE') then to_jsonb(new) end;
  v_row      jsonb := coalesce(to_jsonb(new), to_jsonb(old));
  v_ignore   text[] := array[
    'id', 'password_hash', 'token_hash', 'token', 'raw_payload', 'has_password',
    'updated_at', 'updated_by', 'created_at', 'created_by', 'granted_by', 'granted_at',
    'uploaded_by', 'scheduled_by', 'breakdown', 'storage_path'
  ];
  v_action   varchar(40) := case tg_op when 'INSERT' then 'CREATED' when 'UPDATE' then 'UPDATED' else 'DELETED' end;
  v_changes  jsonb;
  v_entry    jsonb;
  v_project  bigint;
  v_subject  bigint;
  v_label    text;
begin
  if tg_table_name = 'USERS' then
    v_changes := public.fn_opt_log_diff(
      v_old, v_new,
      v_ignore || array['failed_attempts', 'locked_until', 'last_login_at', 'sessions_valid_after']
    );
    v_entry := jsonb_build_object(
      'category', 'USERS',
      'entityType', 'USER',
      'entityId', v_row ->> 'id',
      'entityLabel', (v_row ->> 'full_name') || ' (' || (v_row ->> 'email') || ')',
      'subjectUserId', case when tg_op <> 'DELETE' then v_row ->> 'id' end,
      'subjectName', v_row ->> 'full_name'
    );

    if tg_op = 'UPDATE' then
      if old.password_hash is distinct from new.password_hash then
        v_action := 'PASSWORD_CHANGED';
        v_entry := v_entry || jsonb_build_object('category', 'ACCESS', 'fallbackActorId', new.id);
        v_changes := '{}'::jsonb;
      elsif old.last_login_at is distinct from new.last_login_at and new.last_login_at is not null then
        v_action := 'SIGNED_IN';
        v_entry := v_entry || jsonb_build_object('category', 'ACCESS', 'fallbackActorId', new.id);
        v_changes := '{}'::jsonb;
      elsif new.locked_until is not null and old.locked_until is distinct from new.locked_until then
        v_action := 'ACCOUNT_LOCKED';
        v_entry := v_entry || jsonb_build_object(
          'category', 'ACCESS',
          'fallbackActorId', new.id,
          'metadata', jsonb_build_object('attempts', new.failed_attempts, 'lockedUntil', new.locked_until)
        );
        v_changes := '{}'::jsonb;
      elsif new.failed_attempts > old.failed_attempts then
        v_action := 'SIGN_IN_FAILED';
        v_entry := v_entry || jsonb_build_object(
          'category', 'ACCESS',
          'fallbackActorId', new.id,
          'metadata', jsonb_build_object('attempts', new.failed_attempts)
        );
        v_changes := '{}'::jsonb;
      elsif v_changes = '{}'::jsonb then
        return null;
      end if;
    end if;

  elsif tg_table_name = 'USER_PERMISSIONS' then
    v_action := case tg_op when 'INSERT' then 'PERMISSION_GRANTED' when 'DELETE' then 'PERMISSION_REVOKED' end;
    if v_action is null then
      return null;
    end if;
    select full_name || ' (' || email || ')' into v_label
      from public."USERS" where id = (v_row ->> 'user_id')::bigint;
    v_changes := jsonb_build_object(
      'permission',
      jsonb_build_object(
        'from', case when tg_op = 'DELETE' then v_row -> 'permission_code' end,
        'to',   case when tg_op = 'INSERT' then v_row -> 'permission_code' end
      )
    );
    v_entry := jsonb_build_object(
      'category', 'USERS',
      'entityType', 'USER',
      'entityId', v_row ->> 'user_id',
      'entityLabel', v_label,
      'subjectUserId', v_row ->> 'user_id',
      'metadata', jsonb_build_object('permission', v_row ->> 'permission_code')
    );

  elsif tg_table_name = 'USER_TOKENS' then
    if tg_op = 'INSERT' then
      v_action := case new.purpose when 'INVITE' then 'INVITE_SENT' else 'RESET_REQUESTED' end;
    elsif tg_op = 'UPDATE' and old.used_at is null and new.used_at is not null then
      v_action := case new.purpose when 'INVITE' then 'INVITE_ACCEPTED' else 'PASSWORD_RESET' end;
    else
      return null;
    end if;
    select full_name || ' (' || email || ')' into v_label
      from public."USERS" where id = (v_row ->> 'user_id')::bigint;
    v_changes := '{}'::jsonb;
    v_entry := jsonb_build_object(
      'category', 'ACCESS',
      'entityType', 'USER',
      'entityId', v_row ->> 'user_id',
      'entityLabel', v_label,
      'subjectUserId', v_row ->> 'user_id',
      'fallbackActorId', case when tg_op = 'UPDATE' then v_row ->> 'user_id' end,
      'metadata', jsonb_build_object('expiresAt', v_row ->> 'expires_at')
    );

  elsif tg_table_name = 'COMPANIES' then
    v_changes := public.fn_opt_log_diff(v_old, v_new, v_ignore);
    v_entry := jsonb_build_object(
      'category', 'CATALOG',
      'entityType', 'COMPANY',
      'entityId', v_row ->> 'id',
      'entityLabel', v_row ->> 'trade_name'
    );

  elsif tg_table_name = 'CLIENTS' then
    v_changes := public.fn_opt_log_diff(v_old, v_new, v_ignore);
    v_entry := jsonb_build_object(
      'category', 'CATALOG',
      'entityType', 'CLIENT',
      'entityId', v_row ->> 'id',
      'entityLabel', v_row ->> 'client_name'
    );

  elsif tg_table_name = 'PROJECTS' then
    v_changes := public.fn_opt_log_diff(v_old, v_new, v_ignore || array['closed_at', 'closed_by']);
    v_entry := jsonb_build_object(
      'category', 'CATALOG',
      'entityType', 'PROJECT',
      'entityId', v_row ->> 'id',
      'entityLabel', v_row ->> 'project_name',
      'projectId', case when tg_op <> 'DELETE' then v_row ->> 'id' end
    );
    if tg_op = 'UPDATE' and old.status is distinct from new.status then
      v_action := case when new.status = 'CLOSED' then 'CLOSED' else 'REOPENED' end;
      v_entry := v_entry || jsonb_build_object('fromStatus', old.status, 'toStatus', new.status);
    end if;

  elsif tg_table_name = 'PROJECT_ASSIGNMENTS' then
    v_changes := public.fn_opt_log_diff(v_old, v_new, v_ignore);
    select u.full_name || ' · ' || p.project_name into v_label
      from public."USERS" u, public."PROJECTS" p
     where u.id = (v_row ->> 'consultant_id')::bigint
       and p.id = (v_row ->> 'project_id')::bigint;
    v_entry := jsonb_build_object(
      'category', 'ASSIGNMENT',
      'entityType', 'ASSIGNMENT',
      'entityId', v_row ->> 'id',
      'entityLabel', coalesce(v_label, v_row ->> 'assignment_code'),
      'projectId', v_row ->> 'project_id',
      'subjectUserId', v_row ->> 'consultant_id',
      'metadata', jsonb_build_object('assignmentCode', v_row ->> 'assignment_code')
    );

  elsif tg_table_name = 'ASSIGNMENT_RATE_CHANGES' then
    v_action := case tg_op when 'INSERT' then 'RATE_CHANGE_SCHEDULED' when 'DELETE' then 'RATE_CHANGE_REMOVED' else 'UPDATED' end;
    v_changes := public.fn_opt_log_diff(v_old, v_new, v_ignore || array['assignment_id']);
    select a.project_id, a.consultant_id, u.full_name || ' · ' || p.project_name
      into v_project, v_subject, v_label
      from public."PROJECT_ASSIGNMENTS" a
      join public."USERS" u on u.id = a.consultant_id
      join public."PROJECTS" p on p.id = a.project_id
     where a.id = (v_row ->> 'assignment_id')::bigint;
    if v_project is null and tg_op = 'DELETE' then
      return null;
    end if;
    v_entry := jsonb_build_object(
      'category', 'PAYROLL',
      'entityType', 'ASSIGNMENT',
      'entityId', v_row ->> 'assignment_id',
      'entityLabel', v_label,
      'projectId', v_project,
      'subjectUserId', v_subject
    );

  elsif tg_table_name = 'HOLIDAYS' then
    v_changes := public.fn_opt_log_diff(v_old, v_new, v_ignore);
    v_entry := jsonb_build_object(
      'category', 'PAYROLL',
      'entityType', 'HOLIDAY',
      'entityId', v_row ->> 'id',
      'entityLabel', (v_row ->> 'name') || ' · ' || (v_row ->> 'country_code') || ' · ' || (v_row ->> 'holiday_date')
    );

  elsif tg_table_name = 'PAYROLL_COUNTRY_RULES' then
    v_changes := public.fn_opt_log_diff(v_old, v_new, v_ignore);
    v_entry := jsonb_build_object(
      'category', 'PAYROLL',
      'entityType', 'PAYROLL_RULE',
      'entityLabel', v_row ->> 'country_code'
    );

  elsif tg_table_name = 'PAYROLL_WEEKLY_HOURS' then
    v_changes := public.fn_opt_log_diff(v_old, v_new, v_ignore);
    v_entry := jsonb_build_object(
      'category', 'PAYROLL',
      'entityType', 'PAYROLL_RULE',
      'entityId', v_row ->> 'id',
      'entityLabel', (v_row ->> 'country_code') || ' · ' || (v_row ->> 'effective_from')
    );

  elsif tg_table_name = 'TIMESHEET_PAY' then
    if tg_op <> 'INSERT' then
      return null;
    end if;
    v_action := 'PAY_FROZEN';
    v_changes := '{}'::jsonb;
    v_entry := jsonb_build_object(
      'category', 'PAYROLL',
      'entityType', 'TIMESHEET',
      'entityId', new.timesheet_id,
      'timesheetId', new.timesheet_id,
      'metadata', jsonb_build_object(
        'amount', new.amount, 'currency', new.currency,
        'hourlyRate', new.hourly_rate, 'minutes', new.minutes
      )
    );

  elsif tg_table_name = 'PAYMENT_BATCHES' then
    v_changes := public.fn_opt_log_diff(v_old, v_new, v_ignore);
    v_entry := jsonb_build_object(
      'category', 'PAYROLL',
      'entityType', 'PAYMENT_BATCH',
      'entityId', v_row ->> 'id',
      'entityLabel', v_row ->> 'reference'
    );

  elsif tg_table_name = 'PAYMENTS' then
    v_changes := public.fn_opt_log_diff(v_old, v_new, v_ignore || array['timesheet_id', 'batch_id']);
    v_entry := jsonb_build_object(
      'category', 'PAYROLL',
      'entityType', 'TIMESHEET',
      'entityId', v_row ->> 'timesheet_id',
      'timesheetId', v_row ->> 'timesheet_id'
    );
    if tg_op = 'UPDATE' and old.status is distinct from new.status then
      v_entry := v_entry || jsonb_build_object('fromStatus', old.status, 'toStatus', new.status);
    end if;

  elsif tg_table_name = 'TIMESHEETS' then
    if tg_op <> 'DELETE' then
      return null;
    end if;
    select a.project_id, a.consultant_id into v_project, v_subject
      from public."PROJECT_ASSIGNMENTS" a where a.id = old.assignment_id;
    v_changes := '{}'::jsonb;
    v_entry := jsonb_build_object(
      'category', 'WORKFLOW',
      'entityType', 'TIMESHEET',
      'entityId', old.id,
      'timesheetId', old.id,
      'timesheetCode', old.submission_code,
      'projectId', v_project,
      'subjectUserId', v_subject,
      'fromStatus', old.status,
      'metadata', jsonb_build_object(
        'weekStart', old.week_start_date, 'weekEnd', old.week_end_date,
        'totalHours', old.total_hours, 'cycleNo', old.cycle_no
      )
    );

  elsif tg_table_name in ('TIMESHEET_ATTACHMENTS', 'APPROVAL_ATTACHMENTS') then
    if tg_op = 'UPDATE' then
      return null;
    end if;
    if tg_op = 'DELETE' and not exists (
      select 1 from public."TIMESHEETS" where id = old.timesheet_id
    ) then
      return null;
    end if;
    v_action := case tg_op when 'INSERT' then 'EVIDENCE_UPLOADED' else 'EVIDENCE_REMOVED' end;
    v_changes := '{}'::jsonb;
    v_entry := jsonb_build_object(
      'category', 'EVIDENCE',
      'entityType', 'TIMESHEET',
      'entityId', v_row ->> 'timesheet_id',
      'entityLabel', v_row ->> 'file_name',
      'timesheetId', v_row ->> 'timesheet_id',
      'fallbackActorId', v_row ->> 'uploaded_by',
      'metadata', jsonb_build_object(
        'fileName', v_row ->> 'file_name',
        'sizeBytes', (v_row ->> 'size_bytes')::integer,
        'scope', case when tg_table_name = 'APPROVAL_ATTACHMENTS' then 'APPROVAL' else 'TIMESHEET' end
      )
    );

  elsif tg_table_name = 'NOTIFICATIONS' then
    if tg_op = 'INSERT' then
      v_action := 'NOTIFICATION_CREATED';
    elsif tg_op = 'UPDATE' and old.email_status is distinct from new.email_status
          and new.email_status in ('SENT', 'FAILED', 'SKIPPED') then
      v_action := 'EMAIL_' || new.email_status;
    else
      return null;
    end if;
    v_changes := '{}'::jsonb;
    v_entry := jsonb_build_object(
      'category', 'NOTIFICATION',
      'entityType', 'NOTIFICATION',
      'entityId', new.id,
      'entityLabel', new.title,
      'timesheetId', new.timesheet_id,
      'subjectUserId', new.user_id,
      'metadata', jsonb_build_object(
        'kind', new.kind,
        'title', new.title,
        'attempts', case when tg_op = 'UPDATE' then new.email_attempts end,
        'error', case when new.email_status = 'FAILED' then left(new.email_error, 500) end
      )
    );

  elsif tg_table_name = 'APPROVAL_REQUESTS' then
    if tg_op = 'INSERT' then
      v_action := 'APPROVAL_EMAIL_SENT';
      v_entry := jsonb_build_object('category', 'NOTIFICATION');
    elsif tg_op = 'UPDATE' and old.status is distinct from new.status then
      v_action := case new.status
        when 'APPROVED' then 'CLIENT_APPROVED'
        when 'REJECTED' then 'CLIENT_REJECTED'
        else 'REQUEST_EXPIRED'
      end;
      v_entry := jsonb_build_object(
        'category', 'WORKFLOW',
        'source', 'EXTERNAL',
        'fromStatus', old.status,
        'toStatus', new.status,
        'comments', new.response_note
      );
    else
      return null;
    end if;
    v_changes := '{}'::jsonb;
    v_entry := v_entry || jsonb_build_object(
      'entityType', 'TIMESHEET',
      'entityId', new.timesheet_id,
      'entityLabel', new.recipient_email,
      'timesheetId', new.timesheet_id,
      'metadata', jsonb_build_object(
        'recipientEmail', new.recipient_email,
        'expiresAt', new.expires_at
      )
    );

  else
    return null;
  end if;

  if v_action = 'UPDATED' and v_changes = '{}'::jsonb then
    return null;
  end if;

  if v_action = 'UPDATED' and v_changes ? 'is_active'
     and (select count(*) from jsonb_object_keys(v_changes - 'end_date')) = 1 then
    v_action := case when (v_new ->> 'is_active')::boolean then 'ACTIVATED' else 'DEACTIVATED' end;
  end if;

  perform public.fn_opt_log_write(
    v_entry || jsonb_build_object('action', v_action, 'changes', public.fn_opt_log_resolve(v_changes))
  );

  return null;
end;
$$;

create or replace function public.fn_opt_log_workflow() returns trigger
language plpgsql as $$
declare
  v_timesheet public."TIMESHEETS";
begin
  select * into v_timesheet from public."TIMESHEETS" where id = new.timesheet_id;

  perform public.fn_opt_log_write(jsonb_build_object(
    'occurredAt', new.occurred_at,
    'category', 'WORKFLOW',
    'action', new.event_type,
    'entityType', 'TIMESHEET',
    'entityId', new.timesheet_id,
    'timesheetId', new.timesheet_id,
    'actorId', new.actor_id,
    'actorRoleCode', new.actor_role_code,
    'fromStatus', new.from_status,
    'toStatus', new.to_status,
    'comments', new.comments,
    'metadata', coalesce(new.metadata, '{}'::jsonb) || jsonb_build_object(
      'eventId', new.id,
      'cycleNo', new.cycle_no,
      'fromSeq', new.from_seq,
      'toSeq', new.to_seq,
      'weekStart', v_timesheet.week_start_date,
      'weekEnd', v_timesheet.week_end_date,
      'totalHours', v_timesheet.total_hours
    )
  ));

  return null;
end;
$$;

drop trigger if exists "trg_TIMESHEET_EVENTS_opt_log" on public."TIMESHEET_EVENTS";
create trigger "trg_TIMESHEET_EVENTS_opt_log"
  after insert on public."TIMESHEET_EVENTS"
  for each row execute function public.fn_opt_log_workflow();

drop trigger if exists "trg_TIMESHEETS_opt_log" on public."TIMESHEETS";
create trigger "trg_TIMESHEETS_opt_log"
  after delete on public."TIMESHEETS"
  for each row execute function public.fn_opt_log_capture();

do $$
declare
  v_table text;
begin
  foreach v_table in array array[
    'USERS', 'USER_PERMISSIONS', 'USER_TOKENS', 'COMPANIES', 'CLIENTS', 'PROJECTS',
    'PROJECT_ASSIGNMENTS', 'ASSIGNMENT_RATE_CHANGES', 'HOLIDAYS', 'PAYROLL_COUNTRY_RULES',
    'PAYROLL_WEEKLY_HOURS', 'TIMESHEET_PAY', 'PAYMENT_BATCHES', 'PAYMENTS', 'TIMESHEET_ATTACHMENTS',
    'APPROVAL_ATTACHMENTS', 'NOTIFICATIONS', 'APPROVAL_REQUESTS'
  ]
  loop
    execute format('drop trigger if exists %I on public.%I', 'trg_' || v_table || '_opt_log', v_table);
    execute format(
      'create trigger %I after insert or update or delete on public.%I '
      'for each row execute function public.fn_opt_log_capture()',
      'trg_' || v_table || '_opt_log',
      v_table
    );
  end loop;
end;
$$;

create table if not exists public."FEEDBACK_REPORTS" (
  id                bigint       generated always as identity primary key,
  tracking_hash     char(64)     not null unique,
  category          varchar(30)  not null,
  body              text         not null,
  submitted_on      date         not null default (now() at time zone 'America/Mexico_City')::date,
  status            varchar(15)  not null default 'NEW',
  resolution        text,
  status_changed_at timestamp,
  status_changed_by bigint       references public."USERS"(id) on delete set null,
  constraint "chk_FEEDBACK_REPORTS_category" check (
    category in ('WORK_ENVIRONMENT', 'HARASSMENT', 'WORKLOAD', 'PROJECT_CLIENT', 'TOOLS', 'SUGGESTION', 'OTHER')
  ),
  constraint "chk_FEEDBACK_REPORTS_status" check (status in ('NEW', 'IN_REVIEW', 'RESOLVED', 'ARCHIVED')),
  constraint "chk_FEEDBACK_REPORTS_body" check (char_length(body) between 1 and 5000),
  constraint "chk_FEEDBACK_REPORTS_resolution" check (
    status <> 'RESOLVED' or char_length(coalesce(resolution, '')) > 0
  )
);

create index if not exists "idx_FEEDBACK_REPORTS_status" on public."FEEDBACK_REPORTS" (status);
create index if not exists "idx_FEEDBACK_REPORTS_submitted_on" on public."FEEDBACK_REPORTS" (submitted_on);

create table if not exists public."FEEDBACK_ATTACHMENTS" (
  id           bigint       generated always as identity primary key,
  report_id    bigint       not null references public."FEEDBACK_REPORTS"(id) on delete cascade,
  position     smallint     not null,
  storage_path varchar(400) not null unique,
  mime_type    varchar(120) not null,
  size_bytes   integer      not null,
  constraint "chk_FEEDBACK_ATTACHMENTS_size" check (size_bytes > 0 and size_bytes <= 10485760),
  constraint "uq_FEEDBACK_ATTACHMENTS_report_position" unique (report_id, position)
);

create table if not exists public."FEEDBACK_NOTES" (
  id         bigint      generated always as identity primary key,
  report_id  bigint      not null references public."FEEDBACK_REPORTS"(id) on delete cascade,
  author_id  bigint      references public."USERS"(id) on delete set null,
  kind       varchar(10) not null,
  body       text        not null,
  created_at timestamp   not null default now(),
  constraint "chk_FEEDBACK_NOTES_kind" check (kind in ('INTERNAL', 'REPLY')),
  constraint "chk_FEEDBACK_NOTES_body" check (char_length(body) between 1 and 5000)
);

create index if not exists "idx_FEEDBACK_NOTES_report_id" on public."FEEDBACK_NOTES" (report_id, created_at);

alter table public."USER_PERMISSIONS" drop constraint if exists "chk_USER_PERMISSIONS_permission_code";
alter table public."USER_PERMISSIONS" add constraint "chk_USER_PERMISSIONS_permission_code" check (
  permission_code in (
    'TIMESHEETS_SUBMIT', 'TIMESHEETS_APPROVE', 'CATALOG_MANAGE', 'USERS_MANAGE', 'REPORTS_VIEW',
    'PAYROLL_MANAGE', 'FEEDBACK_REVIEW'
  )
);

alter table public."NOTIFICATIONS" drop constraint if exists "chk_NOTIFICATIONS_kind";
alter table public."NOTIFICATIONS" add constraint "chk_NOTIFICATIONS_kind" check (
  kind is null or
  kind in ('TASK_ASSIGNED', 'REVIEW_REQUESTED', 'APPROVED', 'REJECTED', 'CLOSED', 'REMINDER', 'FEEDBACK_RECEIVED')
);

alter table public."OPT_LOG" drop constraint if exists "chk_OPT_LOG_category";
alter table public."OPT_LOG" add constraint "chk_OPT_LOG_category" check (
  category in (
    'WORKFLOW', 'NOTIFICATION', 'EVIDENCE', 'CATALOG', 'ASSIGNMENT', 'USERS', 'ACCESS', 'PAYROLL',
    'FEEDBACK', 'DATA'
  )
);

create or replace function public.fn_opt_log_feedback() returns trigger
language plpgsql as $$
begin
  if tg_table_name = 'FEEDBACK_REPORTS' then
    if old.status is not distinct from new.status and old.resolution is not distinct from new.resolution then
      return null;
    end if;

    perform public.fn_opt_log_write(jsonb_build_object(
      'category', 'FEEDBACK',
      'action', 'FEEDBACK_STATUS_CHANGED',
      'entityType', 'FEEDBACK',
      'entityId', new.id,
      'entityLabel', '#' || new.id,
      'actorId', new.status_changed_by,
      'fromStatus', old.status,
      'toStatus', new.status,
      'comments', case when new.status = 'RESOLVED' then new.resolution end,
      'metadata', jsonb_build_object('category', new.category)
    ));
  elsif tg_table_name = 'FEEDBACK_NOTES' then
    perform public.fn_opt_log_write(jsonb_build_object(
      'category', 'FEEDBACK',
      'action', case new.kind when 'REPLY' then 'FEEDBACK_REPLY_SENT' else 'FEEDBACK_NOTE_ADDED' end,
      'entityType', 'FEEDBACK',
      'entityId', new.report_id,
      'entityLabel', '#' || new.report_id,
      'actorId', new.author_id,
      'comments', new.body
    ));
  end if;

  return null;
end;
$$;

drop trigger if exists "trg_FEEDBACK_REPORTS_opt_log" on public."FEEDBACK_REPORTS";
create trigger "trg_FEEDBACK_REPORTS_opt_log"
  after update on public."FEEDBACK_REPORTS"
  for each row execute function public.fn_opt_log_feedback();

drop trigger if exists "trg_FEEDBACK_NOTES_opt_log" on public."FEEDBACK_NOTES";
create trigger "trg_FEEDBACK_NOTES_opt_log"
  after insert on public."FEEDBACK_NOTES"
  for each row execute function public.fn_opt_log_feedback();

create or replace function public.fn_opt_log_feedback_access(
  p_report_id     bigint,
  p_action        varchar,
  p_attachment_id bigint default null
) returns void
language plpgsql as $$
begin
  if p_action not in ('FEEDBACK_VIEWED', 'FEEDBACK_EVIDENCE_DOWNLOADED') then
    raise exception 'FEEDBACK_ACTION_NOT_ALLOWED';
  end if;

  perform public.fn_opt_log_write(jsonb_build_object(
    'category', 'FEEDBACK',
    'action', p_action,
    'entityType', 'FEEDBACK',
    'entityId', p_report_id,
    'entityLabel', '#' || p_report_id,
    'metadata', jsonb_build_object('attachmentId', p_attachment_id)
  ));
end;
$$;

insert into public."USER_PERMISSIONS" (user_id, permission_code)
select u.id, 'FEEDBACK_REVIEW'
  from public."USERS" u
  join public."ROLES" r on r.id = u.role_id
 where r.code = 'ADMIN'
on conflict do nothing;

create or replace function public.fn_opt_log_policy_acceptance() returns trigger
language plpgsql as $$
begin
  perform public.fn_opt_log_write(jsonb_build_object(
    'category', 'ACCESS',
    'action', 'POLICY_ACCEPTED',
    'entityType', 'USER',
    'entityId', new.user_id,
    'entityLabel', (select full_name || ' (' || email || ')' from public."USERS" where id = new.user_id),
    'subjectUserId', new.user_id,
    'fallbackActorId', new.user_id,
    'metadata', jsonb_build_object('policy', new.policy_code, 'policyVersion', new.policy_version)
  ));
  return null;
end;
$$;

drop trigger if exists "trg_POLICY_ACCEPTANCES_opt_log" on public."POLICY_ACCEPTANCES";
create trigger "trg_POLICY_ACCEPTANCES_opt_log"
  after insert on public."POLICY_ACCEPTANCES"
  for each row execute function public.fn_opt_log_policy_acceptance();

alter table public."ROLES"                  enable row level security;
alter table public."USERS"                  enable row level security;
alter table public."USER_TOKENS"            enable row level security;
alter table public."POLICY_ACCEPTANCES"     enable row level security;
alter table public."FEEDBACK_REPORTS"       enable row level security;
alter table public."FEEDBACK_ATTACHMENTS"   enable row level security;
alter table public."FEEDBACK_NOTES"         enable row level security;
alter table public."COMPANIES"              enable row level security;
alter table public."CLIENTS"                enable row level security;
alter table public."PROJECTS"               enable row level security;
alter table public."PROJECT_ASSIGNMENTS"    enable row level security;
alter table public."PROJECT_APPROVAL_STEPS" enable row level security;
alter table public."TIMESHEETS"             enable row level security;
alter table public."TIMESHEET_DAYS"         enable row level security;
alter table public."TIMESHEET_ACTIVITIES"   enable row level security;
alter table public."TIMESHEET_APPROVALS"    enable row level security;
alter table public."TIMESHEET_EVENTS"       enable row level security;
alter table public."APPROVAL_REQUESTS"      enable row level security;
alter table public."TIMESHEET_ATTACHMENTS"  enable row level security;
alter table public."ASSIGNMENT_RATE_CHANGES" enable row level security;
alter table public."TIMESHEET_PAY"          enable row level security;
alter table public."NOTIFICATIONS"          enable row level security;
alter table public."PAYMENT_BATCHES"        enable row level security;
alter table public."PAYMENTS"               enable row level security;
alter table public."USER_PERMISSIONS"       enable row level security;
alter table public."HOLIDAYS"               enable row level security;
alter table public."PAYROLL_COUNTRY_RULES"  enable row level security;
alter table public."PAYROLL_WEEKLY_HOURS"   enable row level security;
alter table public."PAYROLL_LEGAL_WEEKLY_HOURS" enable row level security;
alter table public."OPT_LOG"                enable row level security;

insert into public."ROLES" (code, name) values
  ('CONSULTANT',       'Consultant'),
  ('EMPLOYEE',         'Employee'),
  ('MANAGER',          'Manager'),
  ('FINANCE',          'Finance'),
  ('ADMIN',            'Administrator'),
  ('EXTERNAL_MANAGER', 'External manager')
on conflict (code) do nothing;

insert into public."HOLIDAYS" (country_code, holiday_date, name) values
  ('MX', '2025-01-01', 'Año Nuevo'),
  ('MX', '2025-02-03', 'Día de la Constitución'),
  ('MX', '2025-03-17', 'Natalicio de Benito Juárez'),
  ('MX', '2025-05-01', 'Día del Trabajo'),
  ('MX', '2025-09-16', 'Día de la Independencia'),
  ('MX', '2025-11-17', 'Día de la Revolución'),
  ('MX', '2025-12-25', 'Navidad'),
  ('MX', '2026-01-01', 'Año Nuevo'),
  ('MX', '2026-02-02', 'Día de la Constitución'),
  ('MX', '2026-03-16', 'Natalicio de Benito Juárez'),
  ('MX', '2026-05-01', 'Día del Trabajo'),
  ('MX', '2026-09-16', 'Día de la Independencia'),
  ('MX', '2026-11-16', 'Día de la Revolución'),
  ('MX', '2026-12-25', 'Navidad'),
  ('MX', '2027-01-01', 'Año Nuevo'),
  ('MX', '2027-02-01', 'Día de la Constitución'),
  ('MX', '2027-03-15', 'Natalicio de Benito Juárez'),
  ('MX', '2027-05-01', 'Día del Trabajo'),
  ('MX', '2027-09-16', 'Día de la Independencia'),
  ('MX', '2027-11-15', 'Día de la Revolución'),
  ('MX', '2027-12-25', 'Navidad')
on conflict (country_code, holiday_date) do nothing;

insert into public."PAYROLL_COUNTRY_RULES" (
  country_code, overtime_multiplier, overtime_triple_multiplier,
  weekly_double_overtime_hours, holiday_multiplier, sunday_multiplier
) values ('MX', 2, 3, 9, 3, 1.25)
on conflict (country_code) do nothing;

insert into public."PAYROLL_LEGAL_WEEKLY_HOURS" (country_code, effective_from, weekly_hours) values
  ('MX', '1970-01-01', 48),
  ('MX', '2027-01-01', 46),
  ('MX', '2028-01-01', 44),
  ('MX', '2029-01-01', 42),
  ('MX', '2030-01-01', 40)
on conflict (country_code, effective_from) do nothing;

do $$
begin
  if to_regclass('storage.buckets') is null then
    return;
  end if;

  insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
  values (
    'timesheet-evidence',
    'timesheet-evidence',
    false,
    10485760,
    array['application/pdf', 'image/png', 'image/jpeg', 'image/webp']
  )
  on conflict (id) do update
    set public             = false,
        file_size_limit    = excluded.file_size_limit,
        allowed_mime_types = excluded.allowed_mime_types;
end;
$$;

create or replace function public.fn_log_data_export(
  p_kind    varchar,
  p_label   varchar,
  p_records integer default null,
  p_format  varchar default null,
  p_filters jsonb   default '{}'::jsonb
) returns void
language plpgsql as $$
begin
  perform public.fn_opt_log_write(jsonb_build_object(
    'category', 'DATA',
    'action', 'DATA_EXPORTED',
    'entityType', 'EXPORT',
    'entityLabel', p_label,
    'metadata', jsonb_build_object(
      'export', p_kind,
      'format', p_format,
      'records', p_records,
      'filters', nullif(coalesce(p_filters, '{}'::jsonb), '{}'::jsonb)
    )
  ));
end;
$$;

create or replace function public.fn_opt_log_bulk_threshold() returns integer
language sql immutable as $$
  select 10;
$$;

create or replace function public.fn_opt_log_bulk() returns trigger
language plpgsql as $$
declare
  v_count integer;
  v_label text;
begin
  if tg_op = 'DELETE' then
    select count(*) into v_count from old_rows;
  else
    select count(*) into v_count from new_rows;
  end if;

  if v_count < public.fn_opt_log_bulk_threshold() then
    return null;
  end if;

  v_label := case tg_table_name
    when 'USERS'                  then 'Usuarios'
    when 'USER_PERMISSIONS'       then 'Permisos de usuario'
    when 'COMPANIES'              then 'Empresas'
    when 'CLIENTS'                then 'Directores de proyecto'
    when 'PROJECTS'               then 'Proyectos'
    when 'PROJECT_ASSIGNMENTS'    then 'Asignaciones'
    when 'ASSIGNMENT_RATE_CHANGES' then 'Cambios de tarifa'
    when 'PROJECT_APPROVAL_STEPS' then 'Flujos de aprobación'
    when 'HOLIDAYS'               then 'Días festivos'
    when 'PAYROLL_COUNTRY_RULES'  then 'Reglas de nómina'
    when 'PAYROLL_WEEKLY_HOURS'   then 'Horas normales por semana'
    when 'TIMESHEETS'             then 'Timesheets'
    when 'TIMESHEET_APPROVALS'    then 'Aprobaciones de timesheets'
    when 'TIMESHEET_PAY'          then 'Pagos calculados'
    when 'PAYMENT_BATCHES'        then 'Lotes de pago'
    when 'PAYMENTS'               then 'Pagos'
    when 'TIMESHEET_ATTACHMENTS'  then 'Evidencias de timesheets'
    when 'APPROVAL_ATTACHMENTS'   then 'Evidencias de aprobaciones'
    when 'APPROVAL_REQUESTS'      then 'Solicitudes de aprobación por correo'
    else tg_table_name
  end;

  perform public.fn_opt_log_write(jsonb_build_object(
    'category', 'DATA',
    'action', 'BULK_CHANGE',
    'entityType', 'TABLE',
    'entityLabel', v_label,
    'metadata', jsonb_build_object('table', tg_table_name, 'operation', tg_op, 'records', v_count)
  ));

  return null;
end;
$$;

do $$
declare
  v_table text;
begin
  foreach v_table in array array[
    'USERS', 'USER_PERMISSIONS', 'COMPANIES', 'CLIENTS', 'PROJECTS', 'PROJECT_ASSIGNMENTS',
    'ASSIGNMENT_RATE_CHANGES', 'PROJECT_APPROVAL_STEPS', 'HOLIDAYS', 'PAYROLL_COUNTRY_RULES',
    'PAYROLL_WEEKLY_HOURS', 'TIMESHEETS', 'TIMESHEET_APPROVALS', 'TIMESHEET_PAY', 'PAYMENT_BATCHES', 'PAYMENTS',
    'TIMESHEET_ATTACHMENTS', 'APPROVAL_ATTACHMENTS', 'APPROVAL_REQUESTS'
  ]
  loop
    execute format('drop trigger if exists %I on public.%I', 'trg_' || v_table || '_bulk_ins', v_table);
    execute format('drop trigger if exists %I on public.%I', 'trg_' || v_table || '_bulk_upd', v_table);
    execute format('drop trigger if exists %I on public.%I', 'trg_' || v_table || '_bulk_del', v_table);
    execute format(
      'create trigger %I after insert on public.%I referencing new table as new_rows '
      'for each statement execute function public.fn_opt_log_bulk()',
      'trg_' || v_table || '_bulk_ins', v_table
    );
    execute format(
      'create trigger %I after update on public.%I referencing old table as old_rows new table as new_rows '
      'for each statement execute function public.fn_opt_log_bulk()',
      'trg_' || v_table || '_bulk_upd', v_table
    );
    execute format(
      'create trigger %I after delete on public.%I referencing old table as old_rows '
      'for each statement execute function public.fn_opt_log_bulk()',
      'trg_' || v_table || '_bulk_del', v_table
    );
  end loop;
end;
$$;

create or replace function public.fn_reassign_approver(
  p_from_user_id bigint,
  p_to_user_id   bigint,
  p_apply        boolean default false,
  p_actor_id     bigint  default null
) returns jsonb
language plpgsql
as $$
declare
  v_from       public."USERS";
  v_to         public."USERS";
  v_conflicts  jsonb;
  v_pending    jsonb;
  v_flows      jsonb;
  v_managed    jsonb;
  v_clients    jsonb;
  v_row        record;
  v_project    record;
  v_before     jsonb;
  v_after      jsonb;
  v_notified   integer := 0;
begin
  if p_from_user_id is null or p_to_user_id is null then
    raise exception 'APPROVER_REQUIRED';
  end if;

  if p_from_user_id = p_to_user_id then
    raise exception 'SAME_APPROVER';
  end if;

  select * into v_from from public."USERS" where id = p_from_user_id;
  if not found then
    raise exception 'FROM_USER_NOT_FOUND:%', p_from_user_id;
  end if;

  select * into v_to from public."USERS" where id = p_to_user_id;
  if not found then
    raise exception 'TO_USER_NOT_FOUND:%', p_to_user_id;
  end if;

  if not v_to.is_active then
    raise exception 'TO_USER_INACTIVE:%', v_to.user_name;
  end if;

  if not exists (
    select 1 from public."USER_PERMISSIONS"
     where user_id = p_to_user_id and permission_code = 'TIMESHEETS_APPROVE'
  ) then
    raise exception 'TO_USER_WITHOUT_APPROVE_PERMISSION:%', v_to.user_name;
  end if;

  select coalesce(jsonb_agg(p.project_name order by p.project_name), '[]'::jsonb)
    into v_conflicts
    from public."PROJECTS" p
   where p.status = 'ACTIVE'
     and exists (
       select 1 from public."PROJECT_APPROVAL_STEPS" s
        where s.project_id = p.id and s.approver_type = 'USER' and s.user_id = p_from_user_id
     )
     and exists (
       select 1 from public."PROJECT_APPROVAL_STEPS" s
        where s.project_id = p.id and s.approver_type = 'USER' and s.user_id = p_to_user_id
     );

  if jsonb_array_length(v_conflicts) > 0 then
    raise exception 'TO_USER_ALREADY_IN_FLOW:%', v_conflicts::text;
  end if;

  select coalesce(jsonb_agg(t.submission_code order by t.submission_code), '[]'::jsonb)
    into v_conflicts
    from public."TIMESHEETS" t
   where t.status in ('SUBMITTED', 'IN_REVIEW')
     and exists (
       select 1 from public."TIMESHEET_APPROVALS" ap
        where ap.timesheet_id = t.id and ap.cycle_no = t.cycle_no and ap.status = 'PENDING'
          and ap.approver_type = 'USER' and ap.approver_id = p_from_user_id
     )
     and exists (
       select 1 from public."TIMESHEET_APPROVALS" ap
        where ap.timesheet_id = t.id and ap.cycle_no = t.cycle_no
          and ap.approver_type = 'USER' and ap.approver_id = p_to_user_id
     );

  if jsonb_array_length(v_conflicts) > 0 then
    raise exception 'TO_USER_ALREADY_IN_TIMESHEET:%', v_conflicts::text;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'approvalId', ap.id,
           'timesheet', t.submission_code,
           'consultant', u.full_name,
           'project', p.project_name,
           'weekStart', t.week_start_date,
           'seq', ap.seq,
           'isCurrentStep', ap.seq = t.current_seq
         ) order by p.project_name, t.week_start_date, ap.seq), '[]'::jsonb)
    into v_pending
    from public."TIMESHEET_APPROVALS" ap
    join public."TIMESHEETS" t          on t.id = ap.timesheet_id
    join public."PROJECT_ASSIGNMENTS" a on a.id = t.assignment_id
    join public."USERS" u               on u.id = a.consultant_id
    join public."PROJECTS" p            on p.id = a.project_id
   where ap.status = 'PENDING'
     and ap.approver_type = 'USER'
     and ap.approver_id = p_from_user_id
     and ap.cycle_no = t.cycle_no
     and t.status in ('SUBMITTED', 'IN_REVIEW');

  select coalesce(jsonb_agg(jsonb_build_object(
           'project', p.project_name,
           'seq', s.seq
         ) order by p.project_name, s.seq), '[]'::jsonb)
    into v_flows
    from public."PROJECT_APPROVAL_STEPS" s
    join public."PROJECTS" p on p.id = s.project_id
   where s.approver_type = 'USER'
     and s.user_id = p_from_user_id
     and p.status = 'ACTIVE';

  select coalesce(jsonb_agg(p.project_name order by p.project_name), '[]'::jsonb)
    into v_managed
    from public."PROJECTS" p
   where p.manager_id = p_from_user_id
     and p.status = 'ACTIVE';

  select coalesce(jsonb_agg(c.client_name order by c.client_name), '[]'::jsonb)
    into v_clients
    from public."CLIENTS" c
   where c.user_id = p_from_user_id;

  if not coalesce(p_apply, false) then
    return jsonb_build_object(
      'applied', false,
      'from', v_from.full_name,
      'to', v_to.full_name,
      'pendingApprovals', v_pending,
      'approvalFlows', v_flows,
      'managedProjects', v_managed,
      'linkedProjectDirectors', v_clients
    );
  end if;

  for v_row in
    select ap.id, ap.seq, ap.timesheet_id, ap.cycle_no, ap.approver_name,
           t.current_seq, t.submission_code, t.week_start_date, t.total_hours
      from public."TIMESHEET_APPROVALS" ap
      join public."TIMESHEETS" t on t.id = ap.timesheet_id
     where ap.status = 'PENDING'
       and ap.approver_type = 'USER'
       and ap.approver_id = p_from_user_id
       and ap.cycle_no = t.cycle_no
       and t.status in ('SUBMITTED', 'IN_REVIEW')
     for update of ap
  loop
    update public."TIMESHEET_APPROVALS"
       set approver_id   = p_to_user_id,
           approver_name = v_to.full_name
     where id = v_row.id;

    perform public.fn_opt_log_write(jsonb_build_object(
      'category', 'WORKFLOW',
      'action', 'APPROVER_REASSIGNED',
      'entityType', 'TIMESHEET',
      'entityId', v_row.timesheet_id,
      'timesheetId', v_row.timesheet_id,
      'actorId', p_actor_id,
      'changes', jsonb_build_object(
        'approver', jsonb_build_object('from', v_from.full_name, 'to', v_to.full_name)
      ),
      'metadata', jsonb_build_object(
        'approvalId', v_row.id,
        'seq', v_row.seq,
        'cycleNo', v_row.cycle_no,
        'fromUserId', p_from_user_id,
        'toUserId', p_to_user_id
      )
    ));

    if v_row.seq = v_row.current_seq then
      insert into public."NOTIFICATIONS" (user_id, timesheet_id, kind, title, body)
      values (
        p_to_user_id,
        v_row.timesheet_id,
        'REVIEW_REQUESTED',
        'Timesheet ' || v_row.submission_code || ' pendiente de tu revision',
        'Semana del ' || to_char(v_row.week_start_date, 'DD/MM/YYYY')
          || ' con ' || trim(trailing '.' from trim(to_char(v_row.total_hours, 'FM9990.99')))
          || ' horas.'
      );
      v_notified := v_notified + 1;
    end if;
  end loop;

  for v_project in
    select p.id, p.project_name
      from public."PROJECTS" p
     where p.status = 'ACTIVE'
       and exists (
         select 1 from public."PROJECT_APPROVAL_STEPS" s
          where s.project_id = p.id and s.approver_type = 'USER' and s.user_id = p_from_user_id
       )
     for update of p
  loop
    v_before := public.fn_opt_log_approval_flow(v_project.id);

    update public."PROJECT_APPROVAL_STEPS"
       set user_id       = p_to_user_id,
           approver_name = v_to.full_name
     where project_id = v_project.id
       and approver_type = 'USER'
       and user_id = p_from_user_id;

    v_after := public.fn_opt_log_approval_flow(v_project.id);

    perform public.fn_opt_log_write(jsonb_build_object(
      'category', 'CATALOG',
      'action', 'APPROVAL_FLOW_UPDATED',
      'entityType', 'PROJECT',
      'entityId', v_project.id,
      'entityLabel', v_project.project_name,
      'projectId', v_project.id,
      'actorId', p_actor_id,
      'changes', jsonb_build_object('approval_flow', jsonb_build_object('from', v_before, 'to', v_after))
    ));
  end loop;

  update public."PROJECTS"
     set manager_id = p_to_user_id
   where manager_id = p_from_user_id
     and status = 'ACTIVE';

  return jsonb_build_object(
    'applied', true,
    'from', v_from.full_name,
    'to', v_to.full_name,
    'pendingApprovals', v_pending,
    'notified', v_notified,
    'approvalFlows', v_flows,
    'managedProjects', v_managed,
    'linkedProjectDirectors', v_clients
  );
end;
$$;
