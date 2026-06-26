// ============================================================================
// VetPod — TypeScript types for the Supabase schema (FINAL + Candidate Pool)
// Usage: const supabase = createClient<Database>(url, key)
// ============================================================================

// ---------------------------------------------------------------------------
// Enums
// ---------------------------------------------------------------------------
export type UserRole = 'admin' | 'recruiter' | 'candidate' | 'client';

export type CandidateStatus =
  | 'uploaded' | 'invited' | 'training_in_progress' | 'training_completed'
  | 'training_expired' | 'training_failed' | 'qualified' | 'placed' | 'inactive';

export type AvailabilityStatus = 'available' | 'open_to_offers' | 'not_available';

export type CandidateFileType =
  // client-facing
  | 'vetpod_resume' | 'profile_photo' | 'intro_video' | 'roleplay_audio'
  // internal-only
  | 'original_resume' | 'interview_video' | 'certificate' | 'license'
  | 'id_document' | 'reference' | 'other';

export type CourseLevel = 'beginner' | 'intermediate' | 'advanced';

export type TrainingStatus =
  | 'enrolled' | 'in_progress' | 'completed' | 'expired' | 'training_failed' | 'dropped';

export type RequestStatus =
  | 'draft' | 'open' | 'matching' | 'filled' | 'closed' | 'cancelled';

export type MatchStatus =
  | 'recommended' | 'reviewing' | 'interviewing' | 'shortlisted' | 'rejected' | 'hired';

export type PlacementStatus = 'active' | 'completed' | 'terminated';

export type NotificationType =
  | 'training_failed' | 'admin_review_required' | 'course_expired' | 'second_attempt_failed';

// Candidate-pool additions
export type ShiftPreference = 'day' | 'evening' | 'overnight' | 'flexible';
export type EmploymentStatus =
  | 'employed' | 'unemployed' | 'self_employed' | 'student' | 'open_to_work';
export type ProficiencyLevel = 'beginner' | 'intermediate' | 'advanced' | 'expert';

// Learning platform
export type QuestionType =
  | 'multiple_choice' | 'multiple_select' | 'true_false' | 'scenario' | 'short_answer';
export type CertificateStatus = 'pending' | 'issued' | 'revoked';
export type CurriculumStatus = 'draft' | 'published' | 'archived';
export type TrackEnrollmentStatus = 'enrolled' | 'in_progress' | 'completed' | 'withdrawn';
export type TutorRole = 'system' | 'user' | 'assistant';

export type Json =
  | string | number | boolean | null
  | { [key: string]: Json | undefined }
  | Json[];

// ---------------------------------------------------------------------------
// Row / Insert / Update shapes
// ---------------------------------------------------------------------------
export interface Profile {
  id: string; role: UserRole; full_name: string | null; email: string | null;
  phone: string | null; avatar_url: string | null; is_active: boolean;
  created_at: string; updated_at: string;
}
export type ProfileInsert = {
  id: string; role?: UserRole; full_name?: string | null; email?: string | null;
  phone?: string | null; avatar_url?: string | null; is_active?: boolean;
  created_at?: string; updated_at?: string;
};
export type ProfileUpdate = Partial<ProfileInsert>;

export interface Recruiter {
  id: string; profile_id: string; agency_name: string | null;
  territory: string | null; seniority: string | null;
  created_at: string; updated_at: string;
}
export type RecruiterInsert = {
  id?: string; profile_id: string; agency_name?: string | null;
  territory?: string | null; seniority?: string | null;
  created_at?: string; updated_at?: string;
};
export type RecruiterUpdate = Partial<RecruiterInsert>;

export interface Candidate {
  id: string; profile_id: string; recruiter_id: string | null;
  headline: string | null; bio: string | null; specialization: string | null;
  years_experience: number | null; location: string | null; desired_salary: number | null;
  availability: AvailabilityStatus; status: CandidateStatus;
  // candidate-pool expansion
  years_customer_service_experience: number | null;
  years_veterinary_experience: number | null;
  timezone: string | null;
  country: string | null;
  weekly_hours_available: number | null;
  preferred_shift: ShiftPreference | null;
  earliest_start_date: string | null;
  employment_status: EmploymentStatus | null;
  created_at: string; updated_at: string;
}
export type CandidateInsert = {
  id?: string; profile_id: string; recruiter_id?: string | null;
  headline?: string | null; bio?: string | null; specialization?: string | null;
  years_experience?: number | null; location?: string | null; desired_salary?: number | null;
  availability?: AvailabilityStatus; status?: CandidateStatus;
  years_customer_service_experience?: number | null;
  years_veterinary_experience?: number | null;
  timezone?: string | null;
  country?: string | null;
  weekly_hours_available?: number | null;
  preferred_shift?: ShiftPreference | null;
  earliest_start_date?: string | null;
  employment_status?: EmploymentStatus | null;
  created_at?: string; updated_at?: string;
};
export type CandidateUpdate = Partial<CandidateInsert>;

export interface CandidateFile {
  id: string; candidate_id: string; file_type: CandidateFileType;
  bucket_id: string | null; storage_path: string; file_name: string;
  mime_type: string | null; size_bytes: number | null;
  uploaded_by: string | null; created_at: string;
}
export type CandidateFileInsert = {
  id?: string; candidate_id: string; file_type?: CandidateFileType;
  bucket_id?: string | null; storage_path: string; file_name: string;
  mime_type?: string | null; size_bytes?: number | null;
  uploaded_by?: string | null; created_at?: string;
};
export type CandidateFileUpdate = Partial<CandidateFileInsert>;

export interface CandidateAiProfile {
  id: string; candidate_id: string; summary: string | null; approved_summary: string | null;
  skills: Json; strengths: Json; rank_score: number | null;
  model_version: string | null; generated_at: string | null;
  created_at: string; updated_at: string;
}
export type CandidateAiProfileInsert = {
  id?: string; candidate_id: string; summary?: string | null; approved_summary?: string | null;
  skills?: Json; strengths?: Json; rank_score?: number | null;
  model_version?: string | null; generated_at?: string | null;
  created_at?: string; updated_at?: string;
};
export type CandidateAiProfileUpdate = Partial<CandidateAiProfileInsert>;

export interface Course {
  id: string; title: string; description: string | null; category: string | null;
  level: CourseLevel; duration_minutes: number | null; is_published: boolean;
  created_by: string | null; created_at: string; updated_at: string;
}
export type CourseInsert = {
  id?: string; title: string; description?: string | null; category?: string | null;
  level?: CourseLevel; duration_minutes?: number | null; is_published?: boolean;
  created_by?: string | null; created_at?: string; updated_at?: string;
};
export type CourseUpdate = Partial<CourseInsert>;

export interface CandidateCourse {
  id: string; candidate_id: string; course_id: string; status: TrainingStatus;
  attempt_number: number; progress: number; score: number | null;
  enrolled_at: string; expiry_date: string; completed_at: string | null;
  created_at: string; updated_at: string;
}
export type CandidateCourseInsert = {
  id?: string; candidate_id: string; course_id: string; status?: TrainingStatus;
  attempt_number?: number; progress?: number; score?: number | null;
  enrolled_at?: string; completed_at?: string | null;
  created_at?: string; updated_at?: string;
};
export type CandidateCourseUpdate = Partial<CandidateCourseInsert>;

export interface CourseAttempt {
  id: string; candidate_id: string; course_id: string; attempt_number: number;
  score: number | null; started_at: string; completed_at: string | null; created_at: string;
}
export type CourseAttemptInsert = {
  id?: string; candidate_id: string; course_id: string;
  attempt_number?: number; score?: number | null;
  started_at?: string; completed_at?: string | null; created_at?: string;
};
export type CourseAttemptUpdate = Partial<CourseAttemptInsert>;

export interface Badge {
  id: string; candidate_id: string; course_id: string | null;
  badge_name: string; badge_description: string | null; badge_image_url: string | null;
  awarded_at: string; created_at: string;
}
export type BadgeInsert = {
  id?: string; candidate_id: string; course_id?: string | null;
  badge_name: string; badge_description?: string | null; badge_image_url?: string | null;
  awarded_at?: string; created_at?: string;
};
export type BadgeUpdate = Partial<BadgeInsert>;

export interface ClientRequest {
  id: string; client_id: string; recruiter_id: string | null;
  title: string; description: string | null; role_needed: string | null;
  specialization: string | null; location: string | null; headcount: number;
  budget_min: number | null; budget_max: number | null; status: RequestStatus;
  created_at: string; updated_at: string;
}
export type ClientRequestInsert = {
  id?: string; client_id: string; recruiter_id?: string | null;
  title: string; description?: string | null; role_needed?: string | null;
  specialization?: string | null; location?: string | null; headcount?: number;
  budget_min?: number | null; budget_max?: number | null; status?: RequestStatus;
  created_at?: string; updated_at?: string;
};
export type ClientRequestUpdate = Partial<ClientRequestInsert>;

export interface CandidateMatch {
  id: string; client_request_id: string; candidate_id: string;
  match_score: number | null; match_reason: string | null; status: MatchStatus;
  created_at: string;
}
export type CandidateMatchInsert = {
  id?: string; client_request_id: string; candidate_id: string;
  match_score?: number | null; match_reason?: string | null; status?: MatchStatus;
  created_at?: string;
};
export type CandidateMatchUpdate = Partial<CandidateMatchInsert>;

export interface Placement {
  id: string; candidate_id: string; client_id: string; client_request_id: string | null;
  position_title: string; placement_date: string; status: PlacementStatus;
  notes: string | null; created_at: string; updated_at: string;
}
export type PlacementInsert = {
  id?: string; candidate_id: string; client_id: string; client_request_id?: string | null;
  position_title: string; placement_date?: string; status?: PlacementStatus;
  notes?: string | null; created_at?: string; updated_at?: string;
};
export type PlacementUpdate = Partial<PlacementInsert>;

export interface InterviewAnalysis {
  id: string; candidate_id: string; interview_video_file_id: string | null;
  transcript: string | null;
  communication_score: number | null; professionalism_score: number | null;
  confidence_score: number | null; veterinary_knowledge_score: number | null;
  strengths: Json; weaknesses: Json; recommendations: Json;
  analyzed_at: string | null; created_at: string; updated_at: string;
}
export type InterviewAnalysisInsert = {
  id?: string; candidate_id: string; interview_video_file_id?: string | null;
  transcript?: string | null;
  communication_score?: number | null; professionalism_score?: number | null;
  confidence_score?: number | null; veterinary_knowledge_score?: number | null;
  strengths?: Json; weaknesses?: Json; recommendations?: Json;
  analyzed_at?: string | null; created_at?: string; updated_at?: string;
};
export type InterviewAnalysisUpdate = Partial<InterviewAnalysisInsert>;

export interface RoleplaySession {
  id: string; candidate_id: string; course_id: string | null; scenario_name: string;
  attempt_number: number; audio_file_id: string | null; transcript: string | null;
  score: number | null; assessment_score: number | null; grading_criteria: Json; ai_feedback: Json;
  completed_at: string | null; created_at: string; updated_at: string;
}
export type RoleplaySessionInsert = {
  id?: string; candidate_id: string; course_id?: string | null; scenario_name: string;
  attempt_number?: number; audio_file_id?: string | null;
  transcript?: string | null; score?: number | null; assessment_score?: number | null;
  grading_criteria?: Json; ai_feedback?: Json;
  completed_at?: string | null; created_at?: string; updated_at?: string;
};
export type RoleplaySessionUpdate = Partial<RoleplaySessionInsert>;

export interface AdminNotification {
  id: string; type: NotificationType; candidate_id: string | null;
  course_id: string | null; message: string; is_read: boolean; created_at: string;
}
export type AdminNotificationInsert = {
  id?: string; type: NotificationType; candidate_id?: string | null;
  course_id?: string | null; message: string; is_read?: boolean; created_at?: string;
};
export type AdminNotificationUpdate = Partial<AdminNotificationInsert>;

export interface AuditLog {
  id: string; user_id: string | null; entity_type: string; entity_id: string | null;
  action: string; old_values: Json | null; new_values: Json | null; created_at: string;
}
export type AuditLogInsert = {
  id?: string; user_id?: string | null; entity_type: string; entity_id?: string | null;
  action: string; old_values?: Json | null; new_values?: Json | null; created_at?: string;
};
export type AuditLogUpdate = Partial<AuditLogInsert>;

export interface Notification {
  id: string; recipient_id: string; title: string; message: string | null;
  type: string; read: boolean; created_at: string;
}
export type NotificationInsert = {
  id?: string; recipient_id: string; title: string; message?: string | null;
  type?: string; read?: boolean; created_at?: string;
};
export type NotificationUpdate = Partial<NotificationInsert>;

// ----- Candidate Pool: roles, skills, recruiter notes & tags ----------------
export interface Role {
  id: string; name: string; description: string | null; created_at: string;
}
export type RoleInsert = { id?: string; name: string; description?: string | null; created_at?: string };
export type RoleUpdate = Partial<RoleInsert>;

export interface CandidateRole {
  id: string; candidate_id: string; role_id: string; is_primary: boolean; created_at: string;
}
export type CandidateRoleInsert = {
  id?: string; candidate_id: string; role_id: string; is_primary?: boolean; created_at?: string;
};
export type CandidateRoleUpdate = Partial<CandidateRoleInsert>;

export interface Skill {
  id: string; name: string; category: string; created_at: string;
}
export type SkillInsert = { id?: string; name: string; category: string; created_at?: string };
export type SkillUpdate = Partial<SkillInsert>;

export interface CandidateSkill {
  id: string; candidate_id: string; skill_id: string;
  proficiency_level: ProficiencyLevel; years_experience: number | null; created_at: string;
}
export type CandidateSkillInsert = {
  id?: string; candidate_id: string; skill_id: string;
  proficiency_level?: ProficiencyLevel; years_experience?: number | null; created_at?: string;
};
export type CandidateSkillUpdate = Partial<CandidateSkillInsert>;

export interface RecruiterNote {
  id: string; candidate_id: string; recruiter_id: string | null;
  note: string; created_at: string; updated_at: string;
}
export type RecruiterNoteInsert = {
  id?: string; candidate_id: string; recruiter_id?: string | null;
  note: string; created_at?: string; updated_at?: string;
};
export type RecruiterNoteUpdate = Partial<RecruiterNoteInsert>;

export interface RecruiterTag {
  id: string; name: string; color: string | null; created_at: string;
}
export type RecruiterTagInsert = { id?: string; name: string; color?: string | null; created_at?: string };
export type RecruiterTagUpdate = Partial<RecruiterTagInsert>;

export interface CandidateTag {
  id: string; candidate_id: string; tag_id: string; recruiter_id: string | null; created_at: string;
}
export type CandidateTagInsert = {
  id?: string; candidate_id: string; tag_id: string; recruiter_id?: string | null; created_at?: string;
};
export type CandidateTagUpdate = Partial<CandidateTagInsert>;

export interface CandidateWorkHistory {
  id: string; candidate_id: string; job_title: string; organization: string | null;
  start_date: string | null; end_date: string | null; is_current: boolean;
  description: string | null; created_at: string; updated_at: string;
}
export type CandidateWorkHistoryInsert = {
  id?: string; candidate_id: string; job_title: string; organization?: string | null;
  start_date?: string | null; end_date?: string | null; is_current?: boolean;
  description?: string | null; created_at?: string; updated_at?: string;
};
export type CandidateWorkHistoryUpdate = Partial<CandidateWorkHistoryInsert>;

export interface CandidateEducation {
  id: string; candidate_id: string; institution: string; qualification: string | null;
  field_of_study: string | null; start_year: number | null; end_year: number | null;
  description: string | null; created_at: string; updated_at: string;
}
export type CandidateEducationInsert = {
  id?: string; candidate_id: string; institution: string; qualification?: string | null;
  field_of_study?: string | null; start_year?: number | null; end_year?: number | null;
  description?: string | null; created_at?: string; updated_at?: string;
};
export type CandidateEducationUpdate = Partial<CandidateEducationInsert>;

// Client-facing VIEWS (read-only projections)
export interface VetpodResume {
  candidate_id: string; full_name: string | null; professional_summary: string | null;
  primary_role: string | null; secondary_roles: Json | null;
  years_customer_service_experience: number | null; years_veterinary_experience: number | null;
  skills: Json | null; software: Json | null; languages: Json | null;
  country: string | null; timezone: string | null; weekly_hours_available: number | null;
  preferred_shift: ShiftPreference | null; earliest_start_date: string | null;
  badges: Json | null; work_history: Json | null; education: Json | null;
  profile_photo_path: string | null; vetpod_resume_path: string | null; intro_video_path: string | null;
}
export interface RoleplayResult {
  id: string; candidate_id: string; scenario_name: string;
  overall_score: number | null; assessment_score: number | null;
  ai_assessment_summary: string | null; audio_file_id: string | null; completed_at: string | null;
}

export interface CourseModule {
  id: string; course_id: string; title: string; description: string | null;
  display_order: number; estimated_duration_minutes: number | null;
  is_published: boolean; created_at: string; updated_at: string;
}
export type CourseModuleInsert = {
  id?: string; course_id: string; title: string; description?: string | null;
  display_order?: number; estimated_duration_minutes?: number | null;
  is_published?: boolean; created_at?: string; updated_at?: string;
};
export type CourseModuleUpdate = Partial<CourseModuleInsert>;

export interface Lesson {
  id: string; module_id: string; title: string; description: string | null;
  display_order: number; estimated_minutes: number | null;
  is_published: boolean; created_at: string; updated_at: string;
}
export type LessonInsert = {
  id?: string; module_id: string; title: string; description?: string | null;
  display_order?: number; estimated_minutes?: number | null;
  is_published?: boolean; created_at?: string; updated_at?: string;
};
export type LessonUpdate = Partial<LessonInsert>;

export interface LessonContentBlock {
  id: string; lesson_id: string; block_type: string; display_order: number;
  content: Json; created_at: string; updated_at: string;
}
export type LessonContentBlockInsert = {
  id?: string; lesson_id: string; block_type: string; display_order?: number;
  content?: Json; created_at?: string; updated_at?: string;
};
export type LessonContentBlockUpdate = Partial<LessonContentBlockInsert>;

export interface LessonProgress {
  id: string; candidate_id: string; lesson_id: string; completed: boolean;
  completed_at: string | null; time_spent_seconds: number; last_position: Json;
  created_at: string; updated_at: string;
}
export type LessonProgressInsert = {
  id?: string; candidate_id: string; lesson_id: string; completed?: boolean;
  completed_at?: string | null; time_spent_seconds?: number; last_position?: Json;
  created_at?: string; updated_at?: string;
};
export type LessonProgressUpdate = Partial<LessonProgressInsert>;

export interface ModuleAssessment {
  id: string; module_id: string; title: string; passing_score: number;
  time_limit_minutes: number | null; max_attempts: number;
  randomize_questions: boolean; kind: string; is_required: boolean; display_order: number;
  created_at: string; updated_at: string;
}
export type ModuleAssessmentInsert = {
  id?: string; module_id: string; title: string; passing_score?: number;
  time_limit_minutes?: number | null; max_attempts?: number;
  randomize_questions?: boolean; kind?: string; is_required?: boolean; display_order?: number;
  created_at?: string; updated_at?: string;
};
export type ModuleAssessmentUpdate = Partial<ModuleAssessmentInsert>;

export interface AssessmentQuestion {
  id: string; assessment_id: string; question: string; question_type: QuestionType;
  display_order: number; points: number; explanation: string | null;
  created_at: string; updated_at: string;
}
export type AssessmentQuestionInsert = {
  id?: string; assessment_id: string; question: string; question_type: QuestionType;
  display_order?: number; points?: number; explanation?: string | null;
  created_at?: string; updated_at?: string;
};
export type AssessmentQuestionUpdate = Partial<AssessmentQuestionInsert>;

export interface AssessmentOption {
  id: string; question_id: string; option_text: string; display_order: number;
  is_correct: boolean; created_at: string; updated_at: string;
}
export type AssessmentOptionInsert = {
  id?: string; question_id: string; option_text: string; display_order?: number;
  is_correct?: boolean; created_at?: string; updated_at?: string;
};
export type AssessmentOptionUpdate = Partial<AssessmentOptionInsert>;

export interface CandidateAssessmentAttempt {
  id: string; candidate_id: string; assessment_id: string; attempt_number: number;
  score: number | null; passed: boolean; started_at: string; submitted_at: string | null;
  created_at: string; updated_at: string;
}
export type CandidateAssessmentAttemptInsert = {
  id?: string; candidate_id: string; assessment_id: string; attempt_number?: number;
  score?: number | null; passed?: boolean; started_at?: string; submitted_at?: string | null;
  created_at?: string; updated_at?: string;
};
export type CandidateAssessmentAttemptUpdate = Partial<CandidateAssessmentAttemptInsert>;

export interface CandidateQuestionAnswer {
  id: string; attempt_id: string; question_id: string; selected_option_id: string | null;
  text_answer: string | null; is_correct: boolean | null; points_awarded: number | null;
  created_at: string; updated_at: string;
}
export type CandidateQuestionAnswerInsert = {
  id?: string; attempt_id: string; question_id: string; selected_option_id?: string | null;
  text_answer?: string | null; is_correct?: boolean | null; points_awarded?: number | null;
  created_at?: string; updated_at?: string;
};
export type CandidateQuestionAnswerUpdate = Partial<CandidateQuestionAnswerInsert>;

// Candidate-safe quiz views (answer keys hidden)
export interface AssessmentQuestionPublic {
  id: string; assessment_id: string; question: string; question_type: QuestionType;
  display_order: number; points: number;
}
export interface AssessmentOptionPublic {
  id: string; question_id: string; option_text: string; display_order: number;
}

export interface CourseCompletionConfig {
  course_id: string; requires_final: boolean; requires_roleplay: boolean;
  certificate_enabled: boolean; certificate_template: string | null;
  created_at: string; updated_at: string;
}
export type CourseCompletionConfigInsert = {
  course_id: string; requires_final?: boolean; requires_roleplay?: boolean;
  certificate_enabled?: boolean; certificate_template?: string | null;
  created_at?: string; updated_at?: string;
};
export type CourseCompletionConfigUpdate = Partial<CourseCompletionConfigInsert>;

export interface CourseFinalAssessment {
  id: string; course_id: string; module_id: string; created_at: string;
}
export type CourseFinalAssessmentInsert = {
  id?: string; course_id: string; module_id: string; created_at?: string;
};
export type CourseFinalAssessmentUpdate = Partial<CourseFinalAssessmentInsert>;

export interface Certificate {
  id: string; candidate_id: string; course_id: string; status: CertificateStatus;
  certificate_url: string | null; issued_at: string | null;
  created_at: string; updated_at: string;
}
export type CertificateInsert = {
  id?: string; candidate_id: string; course_id: string; status?: CertificateStatus;
  certificate_url?: string | null; issued_at?: string | null;
  created_at?: string; updated_at?: string;
};
export type CertificateUpdate = Partial<CertificateInsert>;

export interface CourseGraduation {
  id: string; candidate_id: string; course_id: string;
  graduated_at: string; created_at: string;
}
export type CourseGraduationInsert = {
  id?: string; candidate_id: string; course_id: string;
  graduated_at?: string; created_at?: string;
};
export type CourseGraduationUpdate = Partial<CourseGraduationInsert>;

export interface CertificationTrack {
  id: string; name: string; slug: string; description: string | null;
  is_published: boolean; created_by: string | null; created_at: string; updated_at: string;
}
export type CertificationTrackInsert = {
  id?: string; name: string; slug: string; description?: string | null;
  is_published?: boolean; created_by?: string | null; created_at?: string; updated_at?: string;
};
export type CertificationTrackUpdate = Partial<CertificationTrackInsert>;

export interface TrackCourse {
  id: string; track_id: string; course_id: string; display_order: number;
  is_required: boolean; created_at: string;
}
export type TrackCourseInsert = {
  id?: string; track_id: string; course_id: string; display_order?: number;
  is_required?: boolean; created_at?: string;
};
export type TrackCourseUpdate = Partial<TrackCourseInsert>;

export interface TrackEnrollment {
  id: string; candidate_id: string; track_id: string; version_id: string | null;
  status: TrackEnrollmentStatus; enrolled_at: string; completed_at: string | null;
  created_at: string; updated_at: string;
}
export type TrackEnrollmentInsert = {
  id?: string; candidate_id: string; track_id: string; version_id?: string | null;
  status?: TrackEnrollmentStatus; enrolled_at?: string; completed_at?: string | null;
  created_at?: string; updated_at?: string;
};
export type TrackEnrollmentUpdate = Partial<TrackEnrollmentInsert>;

export interface CurriculumVersion {
  id: string; track_id: string; version_label: string; status: CurriculumStatus;
  notes: string | null; published_at: string | null; created_by: string | null;
  created_at: string; updated_at: string;
}
export type CurriculumVersionInsert = {
  id?: string; track_id: string; version_label: string; status?: CurriculumStatus;
  notes?: string | null; published_at?: string | null; created_by?: string | null;
  created_at?: string; updated_at?: string;
};
export type CurriculumVersionUpdate = Partial<CurriculumVersionInsert>;

export interface CurriculumVersionCourse {
  id: string; version_id: string; course_id: string; display_order: number;
  is_required: boolean; created_at: string;
}
export type CurriculumVersionCourseInsert = {
  id?: string; version_id: string; course_id: string; display_order?: number;
  is_required?: boolean; created_at?: string;
};
export type CurriculumVersionCourseUpdate = Partial<CurriculumVersionCourseInsert>;

export interface LessonContentVersion {
  id: string; lesson_id: string; version_label: string; blocks_snapshot: Json;
  created_by: string | null; created_at: string;
}
export type LessonContentVersionInsert = {
  id?: string; lesson_id: string; version_label: string; blocks_snapshot?: Json;
  created_by?: string | null; created_at?: string;
};
export type LessonContentVersionUpdate = Partial<LessonContentVersionInsert>;

export interface AiTutorSession {
  id: string; candidate_id: string; course_id: string | null; lesson_id: string | null;
  model: string | null; status: string; metadata: Json;
  started_at: string; ended_at: string | null; created_at: string; updated_at: string;
}
export type AiTutorSessionInsert = {
  id?: string; candidate_id: string; course_id?: string | null; lesson_id?: string | null;
  model?: string | null; status?: string; metadata?: Json;
  started_at?: string; ended_at?: string | null; created_at?: string; updated_at?: string;
};
export type AiTutorSessionUpdate = Partial<AiTutorSessionInsert>;

export interface AiTutorMessage {
  id: string; session_id: string; role: TutorRole; content: string;
  token_count: number | null; created_at: string;
}
export type AiTutorMessageInsert = {
  id?: string; session_id: string; role: TutorRole; content: string;
  token_count?: number | null; created_at?: string;
};
export type AiTutorMessageUpdate = Partial<AiTutorMessageInsert>;

export interface LearningEvent {
  id: string; candidate_id: string | null; event_type: string;
  course_id: string | null; module_id: string | null; lesson_id: string | null;
  assessment_id: string | null; metadata: Json; occurred_at: string; created_at: string;
}
export type LearningEventInsert = {
  id?: string; candidate_id?: string | null; event_type: string;
  course_id?: string | null; module_id?: string | null; lesson_id?: string | null;
  assessment_id?: string | null; metadata?: Json; occurred_at?: string; created_at?: string;
};
export type LearningEventUpdate = Partial<LearningEventInsert>;

// ---------------------------------------------------------------------------
// Database generic
// ---------------------------------------------------------------------------
export interface Database {
  public: {
    Tables: {
      profiles:              { Row: Profile;            Insert: ProfileInsert;            Update: ProfileUpdate };
      recruiters:            { Row: Recruiter;          Insert: RecruiterInsert;          Update: RecruiterUpdate };
      candidates:            { Row: Candidate;          Insert: CandidateInsert;          Update: CandidateUpdate };
      candidate_files:       { Row: CandidateFile;      Insert: CandidateFileInsert;      Update: CandidateFileUpdate };
      candidate_ai_profiles: { Row: CandidateAiProfile; Insert: CandidateAiProfileInsert; Update: CandidateAiProfileUpdate };
      courses:               { Row: Course;             Insert: CourseInsert;             Update: CourseUpdate };
      candidate_courses:     { Row: CandidateCourse;    Insert: CandidateCourseInsert;    Update: CandidateCourseUpdate };
      course_attempts:       { Row: CourseAttempt;      Insert: CourseAttemptInsert;      Update: CourseAttemptUpdate };
      badges:                { Row: Badge;              Insert: BadgeInsert;              Update: BadgeUpdate };
      client_requests:       { Row: ClientRequest;      Insert: ClientRequestInsert;      Update: ClientRequestUpdate };
      candidate_matches:     { Row: CandidateMatch;     Insert: CandidateMatchInsert;     Update: CandidateMatchUpdate };
      placements:            { Row: Placement;          Insert: PlacementInsert;          Update: PlacementUpdate };
      interview_analysis:    { Row: InterviewAnalysis;  Insert: InterviewAnalysisInsert;  Update: InterviewAnalysisUpdate };
      roleplay_sessions:     { Row: RoleplaySession;    Insert: RoleplaySessionInsert;    Update: RoleplaySessionUpdate };
      admin_notifications:   { Row: AdminNotification;  Insert: AdminNotificationInsert;  Update: AdminNotificationUpdate };
      audit_logs:            { Row: AuditLog;           Insert: AuditLogInsert;           Update: AuditLogUpdate };
      notifications:         { Row: Notification;       Insert: NotificationInsert;       Update: NotificationUpdate };
      roles:                 { Row: Role;               Insert: RoleInsert;               Update: RoleUpdate };
      candidate_roles:       { Row: CandidateRole;      Insert: CandidateRoleInsert;      Update: CandidateRoleUpdate };
      skills:                { Row: Skill;              Insert: SkillInsert;              Update: SkillUpdate };
      candidate_skills:      { Row: CandidateSkill;     Insert: CandidateSkillInsert;     Update: CandidateSkillUpdate };
      recruiter_notes:       { Row: RecruiterNote;      Insert: RecruiterNoteInsert;      Update: RecruiterNoteUpdate };
      recruiter_tags:        { Row: RecruiterTag;       Insert: RecruiterTagInsert;       Update: RecruiterTagUpdate };
      candidate_tags:        { Row: CandidateTag;       Insert: CandidateTagInsert;       Update: CandidateTagUpdate };
      candidate_work_history:{ Row: CandidateWorkHistory; Insert: CandidateWorkHistoryInsert; Update: CandidateWorkHistoryUpdate };
      candidate_education:   { Row: CandidateEducation;  Insert: CandidateEducationInsert;  Update: CandidateEducationUpdate };
      course_modules:        { Row: CourseModule;       Insert: CourseModuleInsert;       Update: CourseModuleUpdate };
      lessons:               { Row: Lesson;             Insert: LessonInsert;             Update: LessonUpdate };
      lesson_content_blocks: { Row: LessonContentBlock; Insert: LessonContentBlockInsert; Update: LessonContentBlockUpdate };
      lesson_progress:       { Row: LessonProgress;     Insert: LessonProgressInsert;     Update: LessonProgressUpdate };
      module_assessments:    { Row: ModuleAssessment;   Insert: ModuleAssessmentInsert;   Update: ModuleAssessmentUpdate };
      assessment_questions:  { Row: AssessmentQuestion; Insert: AssessmentQuestionInsert; Update: AssessmentQuestionUpdate };
      assessment_options:    { Row: AssessmentOption;   Insert: AssessmentOptionInsert;   Update: AssessmentOptionUpdate };
      candidate_assessment_attempts: { Row: CandidateAssessmentAttempt; Insert: CandidateAssessmentAttemptInsert; Update: CandidateAssessmentAttemptUpdate };
      candidate_question_answers:    { Row: CandidateQuestionAnswer;    Insert: CandidateQuestionAnswerInsert;    Update: CandidateQuestionAnswerUpdate };
      course_completion_config:      { Row: CourseCompletionConfig;    Insert: CourseCompletionConfigInsert;    Update: CourseCompletionConfigUpdate };
      course_final_assessment:       { Row: CourseFinalAssessment;     Insert: CourseFinalAssessmentInsert;     Update: CourseFinalAssessmentUpdate };
      certificates:                  { Row: Certificate;               Insert: CertificateInsert;               Update: CertificateUpdate };
      course_graduations:            { Row: CourseGraduation;          Insert: CourseGraduationInsert;          Update: CourseGraduationUpdate };
      certification_tracks:          { Row: CertificationTrack;        Insert: CertificationTrackInsert;        Update: CertificationTrackUpdate };
      track_courses:                 { Row: TrackCourse;               Insert: TrackCourseInsert;               Update: TrackCourseUpdate };
      track_enrollments:             { Row: TrackEnrollment;           Insert: TrackEnrollmentInsert;           Update: TrackEnrollmentUpdate };
      curriculum_versions:           { Row: CurriculumVersion;         Insert: CurriculumVersionInsert;         Update: CurriculumVersionUpdate };
      curriculum_version_courses:    { Row: CurriculumVersionCourse;   Insert: CurriculumVersionCourseInsert;   Update: CurriculumVersionCourseUpdate };
      lesson_content_versions:       { Row: LessonContentVersion;      Insert: LessonContentVersionInsert;      Update: LessonContentVersionUpdate };
      ai_tutor_sessions:             { Row: AiTutorSession;            Insert: AiTutorSessionInsert;            Update: AiTutorSessionUpdate };
      ai_tutor_messages:             { Row: AiTutorMessage;            Insert: AiTutorMessageInsert;            Update: AiTutorMessageUpdate };
      learning_events:               { Row: LearningEvent;             Insert: LearningEventInsert;             Update: LearningEventUpdate };
    };
    Views: {
      vetpod_resume:    { Row: VetpodResume };
      roleplay_results: { Row: RoleplayResult };
      assessment_questions_public: { Row: AssessmentQuestionPublic };
      assessment_options_public:   { Row: AssessmentOptionPublic };
    };
    Enums: {
      user_role: UserRole;
      candidate_status: CandidateStatus;
      availability_status: AvailabilityStatus;
      candidate_file_type: CandidateFileType;
      course_level: CourseLevel;
      training_status: TrainingStatus;
      request_status: RequestStatus;
      match_status: MatchStatus;
      placement_status: PlacementStatus;
      notification_type: NotificationType;
      shift_preference: ShiftPreference;
      employment_status: EmploymentStatus;
      proficiency_level: ProficiencyLevel;
      question_type: QuestionType;
      certificate_status: CertificateStatus;
      curriculum_status: CurriculumStatus;
      track_enrollment_status: TrackEnrollmentStatus;
      tutor_role: TutorRole;
    };
  };
}
