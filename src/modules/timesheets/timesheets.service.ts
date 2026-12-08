import { logger } from '../../config/logger.js';
import { ApiError } from '../../utils/ApiError.js';
import { MIN_APPROVAL_STEPS } from '../../utils/approvals.js';
import type { ProjectStatus } from '../../utils/projects.js';
import { RpcError } from '../../utils/rpc.js';
import { queueNotificationEmails } from '../notifications/notifications.emails.js';
import { deliverApprovalRequests } from '../notifications/notifications.mailer.js';
import { zonedWallClock } from '../audit/audit.time.js';
import { weeklyHoursFor } from '../payroll/pay.service.js';
import * as repository from './timesheets.repository.js';
import {
  activityLogCode,
  renderActivityLog,
  type ActivityLogCosts,
  type ActivityLogApproval,
  type ExportFormat,
  type ExportedFile,
} from './timesheets.export.js';
import {
  assertEvidenceAllowed,
  removeEvidence,
  signEvidence,
  timesheetEvidencePath,
  uploadEvidence,
  type UploadedEvidence,
} from '../approvals/approvals.storage.js';
import {
  DAY_MAX_MINUTES,
  HOLIDAY_REST_ACTIVITY,
  HOLIDAY_REST_MINUTES,
  currentWeekStartISO,
  formatMinutes,
  hoursToMinutes,
  isMonday,
  isWeekday,
  isWithinWeek,
  minutesToHours,
  weekEndOf,
} from './timesheets.rules.js';
import type {
  ListTimesheetsQuery,
  SaveDraftInput,
  SummaryQuery,
} from './timesheets.schema.js';
import type { TimesheetStatus } from '../../types/database.types.js';

export type Actor = { id: number; roleCode: string };

export type AssignmentView = {
  id: number;
  startDate: string;
  endDate: string | null;
  assignmentCode: string | null;
  client: { id: number; name: string };
  company: { id: number; name: string } | null;
  project: {
    id: number;
    name: string;
    code: string | null;
    endDate: string | null;
    status: ProjectStatus;
  };
};

export type ApprovalStepView = {
  seq: number;
  approverType: string;
  approverName: string | null;
  approverEmail: string | null;
  approverRoleCode: string | null;
  status: string;
  decidedAt: string | null;
  decidedBy: { id: number; name: string } | null;
  comments: string | null;
};

export type TimesheetView = {
  id: number;
  assignmentId: number;
  assignmentCode: string | null;
  submissionCode: string | null;
  weekStart: string;
  weekEnd: string;
  status: TimesheetStatus;
  totalMinutes: number;
  totalHours: number;
  cycleNo: number;
  currentSeq: number | null;
  submittedAt: string | null;
  updatedAt: string;
  editable: boolean;
  client: { id: number; name: string } | null;
  company: { id: number; name: string } | null;
  project: { id: number; name: string; code: string | null } | null;
  days?: Array<{
    date: string;
    minutes: number;
    note: string | null;
    holidayWorked: boolean;
    activities: Array<{
      lineNo: number;
      minutes: number;
      activity: string;
      holidayRest: boolean;
    }>;
  }>;
  approvals?: ApprovalStepView[];
  attachments?: TimesheetAttachmentView[];
};

export type TimesheetAttachmentView = {
  id: number;
  fileName: string;
  mimeType: string;
  sizeBytes: number;
  uploadedBy: { id: number; name: string | null };
  uploadedAt: string;
};

export const MAX_TIMESHEET_ATTACHMENTS = 5;

export type SubmissionConfirmation = {
  submissionCode: string;
  submittedAt: string | null;
  totalMinutes: number;
  totalHours: number;
  cycleNo: number;
  currentStep: ApprovalStepView | null;
  steps: ApprovalStepView[];
  notifications: { inApp: number; email: number; emailDelivered: number };
};

export type DashboardSummary = {
  monthMinutes: number;
  monthTargetMinutes: number | null;
  pendingCount: number;
  approvedCount: number;
};

const EDITABLE_STATUSES: TimesheetStatus[] = ['DRAFT', 'REJECTED'];

function isEditable(status: TimesheetStatus): boolean {
  return EDITABLE_STATUSES.includes(status);
}

function toAssignmentView(record: repository.AssignmentRecord): AssignmentView | null {
  const project = record.project;
  const client = project?.client;

  if (!project || !client) {
    logger.warn({ assignmentId: record.id }, 'Asignacion sin proyecto o cliente asociado');
    return null;
  }

  return {
    id: record.id,
    startDate: record.start_date,
    endDate: record.end_date,
    assignmentCode: record.assignment_code,
    client: { id: client.id, name: client.client_name },
    company: client.company
      ? { id: client.company.id, name: client.company.trade_name }
      : null,
    project: {
      id: project.id,
      name: project.project_name,
      code: project.code,
      endDate: project.end_date,
      status: project.status,
    },
  };
}

function toApprovalView(record: repository.ApprovalRecord): ApprovalStepView {
  return {
    seq: record.seq,
    approverType: record.approver_type,
    approverName: record.approver?.full_name ?? record.approver_name,
    approverEmail: record.approver_email,
    approverRoleCode: record.approver_role_code,
    status: record.status,
    decidedAt: record.decided_at,
    decidedBy: record.decider ? { id: record.decider.id, name: record.decider.full_name } : null,
    comments: record.comments,
  };
}

function toTimesheetView(record: repository.TimesheetRecord): TimesheetView {
  const project = record.assignment?.project ?? null;
  const client = project?.client ?? null;
  const totalHours = Number(record.total_hours);

  return {
    id: record.id,
    assignmentId: record.assignment_id,
    assignmentCode: record.assignment?.assignment_code ?? null,
    submissionCode: record.submission_code,
    weekStart: record.week_start_date,
    weekEnd: record.week_end_date,
    status: record.status,
    totalMinutes: hoursToMinutes(totalHours),
    totalHours,
    cycleNo: record.cycle_no,
    currentSeq: record.current_seq,
    submittedAt: record.submitted_at,
    updatedAt: record.updated_at,
    editable: isEditable(record.status),
    client: client ? { id: client.id, name: client.client_name } : null,
    company: client?.company
      ? { id: client.company.id, name: client.company.trade_name }
      : null,
    project: project ? { id: project.id, name: project.project_name, code: project.code } : null,
  };
}

export function toTimesheetAttachmentView(
  record: repository.TimesheetAttachmentRecord,
): TimesheetAttachmentView {
  return {
    id: record.id,
    fileName: record.file_name,
    mimeType: record.mime_type,
    sizeBytes: record.size_bytes,
    uploadedBy: { id: record.uploaded_by, name: record.uploader?.full_name ?? null },
    uploadedAt: record.created_at,
  };
}

async function withDetail(record: repository.TimesheetRecord): Promise<TimesheetView> {
  const [days, approvals, attachments] = await Promise.all([
    repository.findDays(record.id),
    repository.findApprovals(record.id, record.cycle_no),
    repository.findTimesheetAttachments(record.id),
  ]);

  return {
    ...toTimesheetView(record),
    days: days.map((day) => ({
      date: day.work_date,
      minutes: hoursToMinutes(Number(day.total_hours)),
      note: day.note,
      holidayWorked: day.holiday_worked,
      activities: day.activities
        .slice()
        .sort((a, b) => a.line_no - b.line_no)
        .map((activity) => ({
          lineNo: activity.line_no,
          minutes: hoursToMinutes(Number(activity.hours)),
          activity: activity.activity,
          holidayRest: activity.holiday_rest,
        })),
    })),
    approvals: approvals.map(toApprovalView),
    attachments: attachments.map(toTimesheetAttachmentView),
  };
}

function assertWeekStart(weekStart: string): void {
  if (!isMonday(weekStart)) {
    throw ApiError.badRequest('La semana debe iniciar en lunes', {
      field: 'weekStart',
      received: weekStart,
    });
  }
}

async function loadOwnAssignment(
  assignmentId: number,
  actor: Actor,
): Promise<repository.AssignmentRecord> {
  const assignment = await repository.findAssignmentById(assignmentId);

  if (!assignment || assignment.consultant_id !== actor.id) {
    throw ApiError.notFound('La asignacion no existe o no te pertenece');
  }

  if (!assignment.is_active) {
    throw ApiError.unprocessable('La asignacion al proyecto ya no esta activa');
  }

  return assignment;
}

function projectCaptureEnd(assignment: repository.AssignmentRecord): string | null {
  return assignment.project?.end_date ?? null;
}

function assertWeekInAssignment(
  assignment: repository.AssignmentRecord,
  weekStart: string,
): void {
  const weekEnd = weekEndOf(weekStart);

  if (weekEnd < assignment.start_date) {
    throw ApiError.unprocessable('La semana es anterior al inicio de tu asignacion', {
      assignmentStartDate: assignment.start_date,
    });
  }

  if (assignment.end_date && weekStart > assignment.end_date) {
    throw ApiError.unprocessable('La semana es posterior al fin de tu asignacion', {
      assignmentEndDate: assignment.end_date,
    });
  }

  const projectEnd = projectCaptureEnd(assignment);

  if (projectEnd && weekStart > projectEnd) {
    throw ApiError.unprocessable('La semana es posterior al cierre del proyecto', {
      code: 'PROJECT_CLOSED',
      projectEndDate: projectEnd,
    });
  }
}

function assertTimesheetOwnership(record: repository.TimesheetRecord, actor: Actor): void {
  if (record.assignment?.consultant_id !== actor.id) {
    throw ApiError.notFound('El timesheet no existe o no te pertenece');
  }
}

export async function listAssignments(actor: Actor): Promise<AssignmentView[]> {
  const records = await repository.findAssignmentsByConsultant(actor.id);

  return records
    .map(toAssignmentView)
    .filter((assignment): assignment is AssignmentView => assignment !== null);
}

export type WeekHolidayView = { date: string; name: string };

async function weekHolidays(
  assignment: repository.AssignmentRecord,
  weekStart: string,
): Promise<WeekHolidayView[]> {
  const rows = await repository.findHolidaysInRange({
    countryCode: assignment.country_code,
    from: weekStart,
    to: weekEndOf(weekStart),
  });

  return rows
    .map((row) => ({ date: row.holiday_date, name: row.name }))
    .sort((left, right) => left.date.localeCompare(right.date));
}

export async function getWeek(
  assignmentId: number,
  weekStart: string,
  actor: Actor,
): Promise<{ timesheet: TimesheetView | null; holidays: WeekHolidayView[] }> {
  assertWeekStart(weekStart);
  const assignment = await loadOwnAssignment(assignmentId, actor);

  const [record, holidays] = await Promise.all([
    repository.findTimesheetByWeek(assignmentId, weekStart),
    weekHolidays(assignment, weekStart),
  ]);

  return { timesheet: record ? await withDetail(record) : null, holidays };
}

export async function getTimesheet(id: number, actor: Actor): Promise<TimesheetView> {
  const record = await repository.findTimesheetById(id);

  if (!record) {
    throw ApiError.notFound('El timesheet no existe');
  }

  assertTimesheetOwnership(record, actor);

  return withDetail(record);
}

const HOLIDAY_REST_ROW = {
  hours: minutesToHours(HOLIDAY_REST_MINUTES),
  activity: HOLIDAY_REST_ACTIVITY,
  holidayRest: true,
};

function holidayRestDay(workDate: string, note: string | null): repository.DraftDayPayload {
  return { workDate, note, holidayWorked: false, activities: [HOLIDAY_REST_ROW] };
}

function buildDraftPayload(
  input: SaveDraftInput,
  assignment: repository.AssignmentRecord,
  holidays: ReadonlySet<string>,
): repository.DraftDayPayload[] {
  const issues: Array<{ path: string; message: string }> = [];
  const days: repository.DraftDayPayload[] = [];
  const projectEnd = projectCaptureEnd(assignment);
  const capturable = (date: string) =>
    date >= assignment.start_date &&
    (!assignment.end_date || date <= assignment.end_date) &&
    (!projectEnd || date <= projectEnd);

  input.days.forEach((day, index) => {
    if (!isWithinWeek(day.date, input.weekStart)) {
      issues.push({
        path: `days.${index}.date`,
        message: `El dia ${day.date} no pertenece a la semana del ${input.weekStart}`,
      });
      return;
    }

    if (day.date < assignment.start_date) {
      issues.push({
        path: `days.${index}.date`,
        message: `El dia ${day.date} es anterior al inicio de tu asignacion`,
      });
      return;
    }

    if (assignment.end_date && day.date > assignment.end_date) {
      issues.push({
        path: `days.${index}.date`,
        message: `El dia ${day.date} es posterior al fin de tu asignacion`,
      });
      return;
    }

    if (projectEnd && day.date > projectEnd) {
      issues.push({
        path: `days.${index}.date`,
        message: `El dia ${day.date} es posterior al cierre del proyecto`,
      });
      return;
    }

    const note = day.note?.trim() || null;
    const activities = day.activities;
    const paidHoliday = holidays.has(day.date) && isWeekday(day.date);

    if (paidHoliday && !(day.holidayWorked && activities.length)) {
      days.push(holidayRestDay(day.date, note));
      return;
    }

    const holidayWorked = holidays.has(day.date) && activities.length > 0;
    const dayMinutes =
      activities.reduce((total, activity) => total + activity.minutes, 0) +
      (paidHoliday ? HOLIDAY_REST_MINUTES : 0);

    if (dayMinutes > DAY_MAX_MINUTES) {
      issues.push({
        path: `days.${index}.activities`,
        message: `El ${day.date} supera el maximo de ${formatMinutes(DAY_MAX_MINUTES)} por dia`,
      });
      return;
    }

    if (!activities.length) return;

    days.push({
      workDate: day.date,
      note,
      holidayWorked,
      activities: [
        ...(paidHoliday ? [HOLIDAY_REST_ROW] : []),
        ...activities.map((activity) => ({
          hours: minutesToHours(activity.minutes),
          activity: activity.activity,
        })),
      ],
    });
  });

  if (issues.length) {
    throw ApiError.unprocessable('El timesheet tiene dias invalidos', issues);
  }

  const sent = new Set(input.days.map((day) => day.date));

  for (const date of holidays) {
    if (
      sent.has(date) ||
      !isWeekday(date) ||
      !isWithinWeek(date, input.weekStart) ||
      !capturable(date)
    ) {
      continue;
    }
    days.push(holidayRestDay(date, null));
  }

  return days.sort((left, right) => left.workDate.localeCompare(right.workDate));
}

function translateRpcFailure(error: RpcError): ApiError {
  switch (error.failure.code) {
    case 'TIMESHEET_LOCKED':
      return new ApiError(
        409,
        'El timesheet ya fue enviado y no admite cambios',
        'TIMESHEET_LOCKED',
        { status: error.failure.detail },
      );
    case 'TIMESHEET_NOT_SUBMITTABLE':
      return new ApiError(
        409,
        'Este timesheet ya esta en el flujo de aprobacion',
        'TIMESHEET_NOT_SUBMITTABLE',
        { status: error.failure.detail },
      );
    case 'TIMESHEET_EMPTY':
      return new ApiError(
        422,
        'Registra al menos una actividad antes de enviar',
        'TIMESHEET_EMPTY',
      );
    case 'NO_APPROVAL_WORKFLOW':
      return new ApiError(
        422,
        'El proyecto no tiene un flujo de aprobacion configurado; contacta a tu manager',
        'NO_APPROVAL_WORKFLOW',
      );
    case 'INCOMPLETE_APPROVAL_WORKFLOW':
      return new ApiError(
        422,
        `El proyecto necesita al menos ${MIN_APPROVAL_STEPS} aprobadores; contacta a tu manager`,
        'INCOMPLETE_APPROVAL_WORKFLOW',
        { steps: Number(error.failure.detail), minApprovers: MIN_APPROVAL_STEPS },
      );
    case 'NO_APPROVER_AVAILABLE':
      return new ApiError(
        422,
        'El primer aprobador del proyecto no tiene a quien notificar; contacta a tu manager',
        'NO_APPROVER_AVAILABLE',
        { seq: Number(error.failure.detail) },
      );
    case 'TIMESHEET_NOT_FOUND':
      return ApiError.notFound('El timesheet no existe');
    case 'INVALID_TIMESHEET_DATA':
      return ApiError.unprocessable(
        'Alguna actividad no cumple las reglas de captura (bloques de 15 minutos, 15 min a 8 h)',
      );
    default:
      logger.error({ failure: error.failure }, 'Fallo no mapeado de la funcion de timesheets');
      return ApiError.internal('No fue posible completar la operacion, intenta de nuevo');
  }
}

async function runRpc<T>(operation: () => Promise<T>): Promise<T> {
  try {
    return await operation();
  } catch (error) {
    if (error instanceof RpcError) {
      throw translateRpcFailure(error);
    }
    throw error;
  }
}

export async function saveDraft(input: SaveDraftInput, actor: Actor): Promise<TimesheetView> {
  assertWeekStart(input.weekStart);

  const assignment = await loadOwnAssignment(input.assignmentId, actor);
  assertWeekInAssignment(assignment, input.weekStart);

  const holidays = await weekHolidays(assignment, input.weekStart);
  const days = buildDraftPayload(
    input,
    assignment,
    new Set(holidays.map((holiday) => holiday.date)),
  );

  const timesheetId = await runRpc(() =>
    repository.saveDraft({
      assignmentId: input.assignmentId,
      weekStart: input.weekStart,
      actorId: actor.id,
      actorRoleCode: actor.roleCode,
      days,
    }),
  );

  logger.info(
    { timesheetId, actorId: actor.id, weekStart: input.weekStart, days: days.length },
    'Borrador de timesheet guardado',
  );

  return getTimesheet(timesheetId, actor);
}

async function assertActivitiesDescribed(timesheetId: number): Promise<void> {
  const days = await repository.findDays(timesheetId);
  const issues: Array<{ path: string; message: string }> = [];

  for (const day of days) {
    for (const activity of day.activities) {
      if (activity.activity.trim().length) continue;

      issues.push({
        path: `days.${day.work_date}.activities.${activity.line_no}.activity`,
        message: `El dia ${day.work_date} tiene una tarea sin descripcion`,
      });
    }
  }

  if (issues.length) {
    throw ApiError.unprocessable('Describe todas las tareas antes de enviar', issues);
  }
}

export async function submitTimesheet(
  id: number,
  actor: Actor,
): Promise<{ timesheet: TimesheetView; confirmation: SubmissionConfirmation }> {
  const record = await repository.findTimesheetById(id);

  if (!record) {
    throw ApiError.notFound('El timesheet no existe');
  }

  assertTimesheetOwnership(record, actor);

  if (!isEditable(record.status)) {
    throw new ApiError(
      409,
      'Este timesheet ya esta en el flujo de aprobacion',
      'TIMESHEET_NOT_SUBMITTABLE',
      { status: record.status },
    );
  }

  const assignment = record.assignment;
  if (!assignment?.project) {
    throw ApiError.internal('El timesheet no tiene un proyecto asociado');
  }

  if (!assignment.is_active) {
    throw ApiError.unprocessable('La asignacion al proyecto ya no esta activa');
  }

  if (record.week_start_date > currentWeekStartISO()) {
    throw new ApiError(422, 'Todavia no puedes enviar una semana futura', 'WEEK_NOT_STARTED', {
      weekStart: record.week_start_date,
    });
  }

  if (Number(record.total_hours) <= 0) {
    throw new ApiError(422, 'Registra al menos una actividad antes de enviar', 'TIMESHEET_EMPTY');
  }

  await assertActivitiesDescribed(record.id);

  const configuredSteps = await repository.countActiveApprovalSteps(assignment.project.id);

  if (!configuredSteps) {
    throw new ApiError(
      422,
      'El proyecto no tiene un flujo de aprobacion configurado; contacta a tu manager',
      'NO_APPROVAL_WORKFLOW',
    );
  }

  if (configuredSteps < MIN_APPROVAL_STEPS) {
    throw new ApiError(
      422,
      `El proyecto necesita al menos ${MIN_APPROVAL_STEPS} aprobadores; contacta a tu manager`,
      'INCOMPLETE_APPROVAL_WORKFLOW',
      { steps: configuredSteps, minApprovers: MIN_APPROVAL_STEPS },
    );
  }

  const routing = await runRpc(() =>
    repository.submit({ timesheetId: id, actorId: actor.id, actorRoleCode: actor.roleCode }),
  );

  const submitted = await repository.findTimesheetById(id);

  if (!submitted?.submission_code) {
    throw ApiError.internal('El envio no genero un codigo de confirmacion');
  }

  const delivery = await deliverApprovalRequests(routing.emailRequests);
  queueNotificationEmails({ timesheetId: id });

  const approvals = await repository.findApprovals(id, submitted.cycle_no);
  const steps = approvals.map(toApprovalView);

  logger.info(
    {
      timesheetId: id,
      actorId: actor.id,
      submissionCode: submitted.submission_code,
      cycleNo: submitted.cycle_no,
      steps: steps.length,
      routedToSeq: routing.currentSeq,
      approverType: routing.route.approverType,
      approverId: routing.route.approverId,
      approverRoleCode: routing.route.approverRoleCode,
      inAppNotifications: routing.notifications.inApp,
      emailRequests: routing.notifications.email,
      emailsDelivered: delivery.delivered,
      emailsFailed: delivery.failed,
    },
    'Timesheet enviado y ruteado al primer aprobador',
  );

  return {
    timesheet: toTimesheetView(submitted),
    confirmation: {
      submissionCode: submitted.submission_code,
      submittedAt: submitted.submitted_at,
      totalMinutes: hoursToMinutes(Number(submitted.total_hours)),
      totalHours: Number(submitted.total_hours),
      cycleNo: submitted.cycle_no,
      currentStep: steps.find((step) => step.seq === submitted.current_seq) ?? null,
      steps,
      notifications: {
        inApp: routing.notifications.inApp,
        email: routing.notifications.email,
        emailDelivered: delivery.delivered,
      },
    },
  };
}

export async function discardDraft(id: number, actor: Actor): Promise<void> {
  const record = await repository.findTimesheetById(id);

  if (!record) {
    throw ApiError.notFound('El timesheet no existe');
  }

  assertTimesheetOwnership(record, actor);

  if (record.status !== 'DRAFT') {
    throw ApiError.unprocessable('Solo se descartan timesheets en borrador', {
      status: record.status,
    });
  }

  const attachments = await repository.findTimesheetAttachments(id);

  await repository.deleteTimesheet(id);
  await Promise.all(attachments.map((attachment) => removeEvidence(attachment.storage_path)));

  logger.info(
    { timesheetId: id, actorId: actor.id, weekStart: record.week_start_date },
    'Borrador de timesheet descartado',
  );
}

async function loadOwnTimesheet(
  id: number,
  actor: Actor,
): Promise<repository.TimesheetRecord> {
  const record = await repository.findTimesheetById(id);

  if (!record) {
    throw ApiError.notFound('El timesheet no existe');
  }

  assertTimesheetOwnership(record, actor);

  return record;
}

function assertEvidenceEditable(record: repository.TimesheetRecord): void {
  if (!isEditable(record.status)) {
    throw new ApiError(
      422,
      'Las evidencias solo se modifican en borrador o rechazado',
      'EVIDENCE_LOCKED',
      { status: record.status },
    );
  }
}

export async function attachTimesheetEvidence(
  id: number,
  file: UploadedEvidence | null,
  actor: Actor,
): Promise<TimesheetAttachmentView> {
  if (!file) {
    throw ApiError.badRequest('Adjunta un archivo de evidencia', { field: 'evidence' });
  }

  assertEvidenceAllowed(file);

  const record = await loadOwnTimesheet(id, actor);
  assertEvidenceEditable(record);

  const current = await repository.findTimesheetAttachments(id);

  if (current.length >= MAX_TIMESHEET_ATTACHMENTS) {
    throw new ApiError(
      422,
      `Un timesheet admite como maximo ${MAX_TIMESHEET_ATTACHMENTS} evidencias`,
      'EVIDENCE_LIMIT',
      { max: MAX_TIMESHEET_ATTACHMENTS },
    );
  }

  const path = timesheetEvidencePath(id, file);
  await uploadEvidence(path, file);

  try {
    const created = await repository.insertTimesheetAttachment({
      timesheetId: id,
      uploadedBy: actor.id,
      storagePath: path,
      fileName: file.originalName,
      mimeType: file.mimeType,
      sizeBytes: file.size,
    });

    logger.info({ timesheetId: id, attachmentId: created.id, actorId: actor.id }, 'Evidencia de timesheet adjunta');

    return toTimesheetAttachmentView(created);
  } catch (error) {
    await removeEvidence(path);
    throw error;
  }
}

async function loadTimesheetAttachment(
  timesheetId: number,
  attachmentId: number,
): Promise<repository.TimesheetAttachmentRecord> {
  const attachment = await repository.findTimesheetAttachmentById(attachmentId);

  if (!attachment || attachment.timesheet_id !== timesheetId) {
    throw ApiError.notFound('La evidencia no existe');
  }

  return attachment;
}

export async function signTimesheetAttachment(
  timesheetId: number,
  attachmentId: number,
): Promise<{ url: string; fileName: string; mimeType: string }> {
  const attachment = await loadTimesheetAttachment(timesheetId, attachmentId);

  return {
    url: await signEvidence(attachment.storage_path),
    fileName: attachment.file_name,
    mimeType: attachment.mime_type,
  };
}

export async function getTimesheetEvidenceLink(
  id: number,
  attachmentId: number,
  actor: Actor,
): Promise<{ url: string; fileName: string; mimeType: string }> {
  await loadOwnTimesheet(id, actor);
  return signTimesheetAttachment(id, attachmentId);
}

export async function removeTimesheetEvidence(
  id: number,
  attachmentId: number,
  actor: Actor,
): Promise<void> {
  const record = await loadOwnTimesheet(id, actor);
  assertEvidenceEditable(record);

  const attachment = await loadTimesheetAttachment(id, attachmentId);

  await repository.deleteTimesheetAttachment(attachment.id);
  await removeEvidence(attachment.storage_path);

  logger.info({ timesheetId: id, attachmentId, actorId: actor.id }, 'Evidencia de timesheet eliminada');
}

export async function listMyTimesheets(
  query: ListTimesheetsQuery,
  actor: Actor,
): Promise<{ timesheets: TimesheetView[]; total: number }> {
  const { rows, total } = await repository.findTimesheetsByConsultant({
    consultantId: actor.id,
    page: query.page,
    pageSize: query.pageSize,
    status: query.status === 'all' || query.status === 'sent' ? undefined : query.status,
    excludeStatus: query.status === 'sent' ? 'DRAFT' : undefined,
  });

  const approvals = await repository.findApprovalsForTimesheets(rows.map((row) => row.id));

  return {
    timesheets: rows.map((row) => ({
      ...toTimesheetView(row),
      approvals: approvals
        .filter((approval) => approval.timesheet_id === row.id && approval.cycle_no === row.cycle_no)
        .map(toApprovalView),
    })),
    total,
  };
}

function monthRange(month: string | undefined): { from: string; to: string } {
  const reference = month ? `${month}-01` : `${new Date().toISOString().slice(0, 7)}-01`;
  const start = new Date(`${reference}T00:00:00.000Z`);
  const end = new Date(Date.UTC(start.getUTCFullYear(), start.getUTCMonth() + 1, 0));

  return { from: start.toISOString().slice(0, 10), to: end.toISOString().slice(0, 10) };
}

export async function getSummary(query: SummaryQuery, actor: Actor): Promise<DashboardSummary> {
  const { from, to } = monthRange(query.month);

  const [hours, pendingCount, approvedCount] = await Promise.all([
    repository.sumHoursInRange(actor.id, from, to),
    repository.countOpenTimesheets(actor.id),
    repository.countSettledTimesheets(actor.id),
  ]);

  return {
    monthMinutes: hoursToMinutes(hours),
    monthTargetMinutes: null,
    pendingCount,
    approvedCount,
  };
}

export type TeamTimesheetView = TimesheetView & {
  owner: { fullName: string; jobTitle: string | null; roleCode: string };
};

export type TeamSummaryView = {
  monthMinutes: number;
  pendingReviewCount: number;
  approvedCount: number;
};

function toTeamTimesheetView(record: repository.TeamTimesheetRecord): TeamTimesheetView {
  const totalHours = Number(record.total_hours);

  return {
    id: record.id,
    assignmentId: record.assignment_id,
    assignmentCode: record.assignment_code,
    submissionCode: record.submission_code,
    weekStart: record.week_start_date,
    weekEnd: record.week_end_date,
    status: record.status,
    totalMinutes: hoursToMinutes(totalHours),
    totalHours,
    cycleNo: record.cycle_no,
    currentSeq: record.current_seq,
    submittedAt: record.submitted_at,
    updatedAt: record.updated_at,
    editable: false,
    client: { id: record.client_id, name: record.client_name },
    company:
      record.company_id && record.company_name
        ? { id: record.company_id, name: record.company_name }
        : null,
    project: { id: record.project_id, name: record.project_name, code: record.project_code },
    owner: {
      fullName: record.consultant_name,
      jobTitle: record.consultant_job_title,
      roleCode: record.consultant_role_code,
    },
  };
}

export async function listTeamTimesheets(
  query: { page: number; pageSize: number },
  actor: Actor,
): Promise<{ timesheets: TeamTimesheetView[]; total: number }> {
  const { rows, total } = await repository.findTeamTimesheets({
    actorId: actor.id,
    roleCode: actor.roleCode,
    page: query.page,
    pageSize: query.pageSize,
  });

  const approvals = await repository.findApprovalsForTimesheets(rows.map((row) => row.id));

  return {
    timesheets: rows.map((row) => ({
      ...toTeamTimesheetView(row),
      approvals: approvals
        .filter((approval) => approval.timesheet_id === row.id && approval.cycle_no === row.cycle_no)
        .map(toApprovalView),
    })),
    total,
  };
}

export async function getTeamSummary(
  query: SummaryQuery,
  actor: Actor,
): Promise<TeamSummaryView> {
  const { from, to } = monthRange(query.month);

  const summary = await repository.findTeamSummary({
    actorId: actor.id,
    roleCode: actor.roleCode,
    from,
    to,
  });

  return {
    monthMinutes: hoursToMinutes(summary.monthHours),
    pendingReviewCount: summary.openCount,
    approvedCount: summary.approvedCount,
  };
}

export type ExportCosts = ActivityLogCosts & {
  timesheetIds: number[];
  periodStart: string;
  periodEnd: string;
  days: { date: string; minutes: number; hourlyRate: number; amount: number }[];
};

const FORTNIGHT_STATUSES: TimesheetStatus[] = ['SUBMITTED', 'IN_REVIEW', 'APPROVED', 'CLOSED', 'PAID'];

function isoOf(year: number, month: number, day: number): string {
  return `${year}-${String(month).padStart(2, '0')}-${String(day).padStart(2, '0')}`;
}

export function fortnightOf(iso: string): { from: string; to: string } {
  const [year, month, day] = iso.split('-').map(Number) as [number, number, number];
  const lastDay = new Date(Date.UTC(year, month, 0)).getUTCDate();

  return day <= 15
    ? { from: isoOf(year, month, 1), to: isoOf(year, month, 15) }
    : { from: isoOf(year, month, 16), to: isoOf(year, month, lastDay) };
}

export async function findFortnightTimesheets(
  timesheetId: number,
): Promise<{ period: { from: string; to: string }; timesheetIds: number[] }> {
  const record = await repository.findTimesheetById(timesheetId);

  if (!record) {
    throw ApiError.notFound('El timesheet no existe');
  }

  const period = fortnightOf(record.week_start_date);
  const ids = await repository.findAssignmentTimesheetIdsInRange({
    assignmentId: record.assignment_id,
    from: period.from,
    to: period.to,
    statuses: FORTNIGHT_STATUSES,
  });

  return { period, timesheetIds: ids.includes(record.id) ? ids : [...ids, record.id] };
}

const APPROVER_ROLE_LABELS: Record<string, string> = {
  ADMIN: 'Administrator',
  MANAGER: 'Manager',
  FINANCE: 'Finance',
};

function approverLabel(step: ApprovalStepView): string {
  return (
    step.approverName ??
    step.approverEmail ??
    APPROVER_ROLE_LABELS[step.approverRoleCode ?? ''] ??
    `Step ${step.seq}`
  );
}

const APPROVAL_STATUS_LABELS: Record<string, string> = {
  PENDING: 'Pending',
  APPROVED: 'Approved',
  REJECTED_TO_PREVIOUS: 'Returned',
  REJECTED_TO_CONSULTANT: 'Returned',
};

function wallClock(timestamp: string): string {
  const utc = /(z|[+-]\d{2}(:?\d{2})?)$/i.test(timestamp) ? timestamp : `${timestamp}Z`;
  return zonedWallClock(new Date(utc)).toISOString().slice(0, 16);
}

function approvalDate(decidedAt: string): string {
  return wallClock(decidedAt).slice(0, 10);
}

function toActivityLogApproval(step: ApprovalStepView): ActivityLogApproval {
  const approver = approverLabel(step);
  const decider = step.decidedBy?.name;

  return {
    seq: step.seq,
    approver: decider && decider !== approver ? `${approver} (${decider})` : approver,
    approved: step.status === 'APPROVED',
    approvedOn: step.status === 'APPROVED' && step.decidedAt ? approvalDate(step.decidedAt) : null,
    status: APPROVAL_STATUS_LABELS[step.status] ?? step.status,
    comments: step.comments?.trim() || null,
  };
}

function sortedActivities(day: repository.DayRecord) {
  return day.activities.slice().sort((a, b) => a.line_no - b.line_no);
}

export async function exportTimesheetById(
  timesheetId: number,
  format: ExportFormat,
  costs: ExportCosts | null = null,
): Promise<ExportedFile> {
  const record = await repository.findTimesheetById(timesheetId);

  if (!record) {
    throw ApiError.notFound('El timesheet no existe');
  }

  const assignment = await repository.findExportAssignment(record.assignment_id);

  if (!assignment) {
    throw ApiError.notFound('La asignacion del timesheet no existe');
  }

  const [dayGroups, approvals, holidays, submission, weeklyHours] = await Promise.all([
    Promise.all((costs?.timesheetIds ?? [record.id]).map((id) => repository.findDays(id))),
    repository.findApprovals(record.id, record.cycle_no),
    repository.findHolidaysInRange({
      countryCode: assignment.country_code,
      from: costs?.periodStart ?? record.week_start_date,
      to: costs?.periodEnd ?? record.week_end_date,
    }),
    repository.findLastSubmission(record.id, record.cycle_no),
    weeklyHoursFor(assignment.country_code, costs?.periodStart ?? record.week_start_date),
  ]);
  const days = dayGroups.flat();
  const submittedAt = submission?.occurred_at ?? record.submitted_at;
  const submitter = submission?.actor ?? assignment.consultant;
  const daysByDate = new Map(days.map((day) => [day.work_date, day]));
  const holidayNames = new Map(holidays.map((holiday) => [holiday.holiday_date, holiday.name]));

  const noteOf = (date: string) => daysByDate.get(date)?.note ?? holidayNames.get(date) ?? null;

  const rows = days.flatMap((day) =>
    sortedActivities(day).map((activity) => ({
      date: day.work_date,
      hours: Number(activity.hours),
      activity: activity.activity,
      note: noteOf(day.work_date),
    })),
  );

  return renderActivityLog(
    {
      code: activityLogCode(assignment.start_date, assignment.consultant?.full_name ?? ''),
      consultantName: assignment.consultant?.full_name ?? '',
      assignmentCode: assignment.assignment_code?.trim() || null,
      projectName: assignment.project?.project_name ?? '',
      submission: submittedAt
        ? {
            name: submitter?.full_name ?? '',
            email: submitter?.email ?? '',
            code: record.submission_code,
            submittedAt: wallClock(submittedAt),
          }
        : null,
      dailyHours: Number(assignment.daily_hours),
      weeklyHours,
      periodStart: costs?.periodStart ?? record.week_start_date,
      periodEnd: costs?.periodEnd ?? record.week_end_date,
      rows: costs
        ? costs.days.map((day) => {
            const detail = daysByDate.get(day.date);

            return {
              date: day.date,
              hours: minutesToHours(day.minutes),
              activity: detail
                ? sortedActivities(detail)
                    .map((activity) => activity.activity)
                    .join('\n')
                : '',
              note: noteOf(day.date),
              hourlyRate: day.hourlyRate,
              amount: day.amount,
            };
          })
        : rows,
      approvals: approvals.map(toApprovalView).map(toActivityLogApproval),
      costs: costs ? { currency: costs.currency, amount: costs.amount, rates: costs.rates } : null,
    },
    format,
  );
}

export async function exportOwnTimesheet(
  id: number,
  format: ExportFormat,
  actor: Actor,
): Promise<ExportedFile> {
  await loadOwnTimesheet(id, actor);
  return exportTimesheetById(id, format);
}
