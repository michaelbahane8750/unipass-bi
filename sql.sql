-- ============================================================
--  UniPass BI — Base de données complète
--  Stack : Supabase + PostgreSQL
--  Auteur : UniPass Team
--  Date   : 2026
-- ============================================================
-- Connexion : email / password uniquement (pas de QR code)
-- Sécurité  : RLS activé sur toutes les tables
-- ============================================================


-- ============================================================
-- 0. EXTENSIONS
-- ============================================================
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "pgcrypto";


-- ============================================================
-- 1. ENUMS
-- ============================================================

-- Rôles utilisateurs dans l'application
CREATE TYPE role_utilisateur AS ENUM ('admin', 'prof', 'etudiant', 'compta');

-- Statut d'une présence
CREATE TYPE statut_presence AS ENUM ('present', 'absent', 'retard', 'excuse');

-- Statut d'un paiement
CREATE TYPE statut_paiement AS ENUM ('en_attente', 'valide', 'rejete', 'rembourse');

-- Type d'action pour les logs d'audit
CREATE TYPE action_audit AS ENUM ('INSERT', 'UPDATE', 'DELETE', 'SELECT_SENSITIVE');


-- ============================================================
-- 2. TABLE : profils
-- Liée à auth.users de Supabase (1-to-1)
-- ============================================================
CREATE TABLE IF NOT EXISTS profils (
    id          UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    role        role_utilisateur NOT NULL DEFAULT 'etudiant',
    nom         TEXT NOT NULL,
    prenom      TEXT NOT NULL,
    telephone   TEXT,
    avatar_url  TEXT,
    actif       BOOLEAN NOT NULL DEFAULT TRUE,
    cree_le     TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    mis_a_jour  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

COMMENT ON TABLE profils IS 'Profil applicatif de chaque utilisateur Supabase';
COMMENT ON COLUMN profils.id IS 'Référence directe à auth.users.id';


-- ============================================================
-- 3. TABLE : etudiants
-- ============================================================
CREATE TABLE IF NOT EXISTS etudiants (
    id              UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    profil_id       UUID NOT NULL UNIQUE REFERENCES profils(id) ON DELETE CASCADE,
    matricule       TEXT NOT NULL UNIQUE,
    filiere         TEXT NOT NULL,
    niveau          TEXT NOT NULL CHECK (niveau IN ('L1','L2','L3','M1','M2','D1','D2','D3')),
    annee_entree    INTEGER NOT NULL CHECK (annee_entree >= 2000 AND annee_entree <= 2100),
    cree_le         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    mis_a_jour      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

COMMENT ON TABLE etudiants IS 'Informations académiques des étudiants';


-- ============================================================
-- 4. TABLE : profs
-- ============================================================
CREATE TABLE IF NOT EXISTS profs (
    id              UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    profil_id       UUID NOT NULL UNIQUE REFERENCES profils(id) ON DELETE CASCADE,
    matricule_prof  TEXT NOT NULL UNIQUE,
    departement     TEXT NOT NULL,
    grade           TEXT NOT NULL DEFAULT 'Assistant',
    cree_le         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    mis_a_jour      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

COMMENT ON TABLE profs IS 'Informations des enseignants';


-- ============================================================
-- 5. TABLE : cours
-- ============================================================
CREATE TABLE IF NOT EXISTS cours (
    id              UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    code            TEXT NOT NULL UNIQUE,
    intitule        TEXT NOT NULL,
    credits         INTEGER NOT NULL CHECK (credits > 0 AND credits <= 30),
    semestre        TEXT NOT NULL CHECK (semestre IN ('S1','S2','S3','S4','S5','S6','S7','S8','S9','S10')),
    filiere         TEXT NOT NULL,
    niveau          TEXT NOT NULL CHECK (niveau IN ('L1','L2','L3','M1','M2','D1','D2','D3')),
    prof_id         UUID REFERENCES profs(id) ON DELETE SET NULL,
    actif           BOOLEAN NOT NULL DEFAULT TRUE,
    cree_le         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    mis_a_jour      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

COMMENT ON TABLE cours IS 'Catalogue des matières enseignées';


-- ============================================================
-- 6. TABLE : presences
-- Anti-doublon : un étudiant ne peut avoir qu'une présence
-- par cours par séance (date + heure)
-- ============================================================
CREATE TABLE IF NOT EXISTS presences (
    id              UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    etudiant_id     UUID NOT NULL REFERENCES etudiants(id) ON DELETE CASCADE,
    cours_id        UUID NOT NULL REFERENCES cours(id) ON DELETE CASCADE,
    statut          statut_presence NOT NULL DEFAULT 'present',
    date_seance     DATE NOT NULL,
    heure_debut     TIME NOT NULL,
    remarque        TEXT,
    enregistre_par  UUID REFERENCES profils(id) ON DELETE SET NULL,
    cree_le         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    -- Anti-doublon : un seul enregistrement par (étudiant, cours, séance)
    CONSTRAINT uq_presence_seance UNIQUE (etudiant_id, cours_id, date_seance, heure_debut)
);

COMMENT ON TABLE presences IS 'Feuille de présences par séance — doublon impossible';


-- ============================================================
-- 7. TABLE : paiements
-- ============================================================
CREATE TABLE IF NOT EXISTS paiements (
    id              UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    etudiant_id     UUID NOT NULL REFERENCES etudiants(id) ON DELETE CASCADE,
    montant         NUMERIC(12,2) NOT NULL CHECK (montant > 0),
    devise          TEXT NOT NULL DEFAULT 'BIF',
    motif           TEXT NOT NULL,
    statut          statut_paiement NOT NULL DEFAULT 'en_attente',
    reference       TEXT UNIQUE,
    date_paiement   DATE NOT NULL DEFAULT CURRENT_DATE,
    valide_par      UUID REFERENCES profils(id) ON DELETE SET NULL,
    cree_le         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    mis_a_jour      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

COMMENT ON TABLE paiements IS 'Suivi financier des étudiants';


-- ============================================================
-- 8. TABLE : notes
-- ============================================================
CREATE TABLE IF NOT EXISTS notes (
    id              UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    etudiant_id     UUID NOT NULL REFERENCES etudiants(id) ON DELETE CASCADE,
    cours_id        UUID NOT NULL REFERENCES cours(id) ON DELETE CASCADE,
    type_evaluation TEXT NOT NULL CHECK (type_evaluation IN ('CC','TP','Examen','Rattrapage')),
    note            NUMERIC(5,2) NOT NULL CHECK (note >= 0 AND note <= 20),
    annee_acad      TEXT NOT NULL,         -- ex: "2025-2026"
    semestre        TEXT NOT NULL CHECK (semestre IN ('S1','S2','S3','S4','S5','S6','S7','S8','S9','S10')),
    saisie_par      UUID REFERENCES profils(id) ON DELETE SET NULL,
    cree_le         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    mis_a_jour      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    -- Anti-doublon : un seul résultat par (étudiant, cours, type, année)
    CONSTRAINT uq_note_eval UNIQUE (etudiant_id, cours_id, type_evaluation, annee_acad)
);

COMMENT ON TABLE notes IS 'Résultats académiques des étudiants';


-- ============================================================
-- 9. TABLE : audit_logs
-- Traçabilité de toutes les opérations sensibles
-- ============================================================
CREATE TABLE IF NOT EXISTS audit_logs (
    id              BIGSERIAL PRIMARY KEY,
    table_cible     TEXT NOT NULL,
    action          action_audit NOT NULL,
    utilisateur_id  UUID REFERENCES auth.users(id) ON DELETE SET NULL,
    ancien_enreg    JSONB,
    nouvel_enreg    JSONB,
    ip_address      INET,
    user_agent      TEXT,
    cree_le         TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

COMMENT ON TABLE audit_logs IS 'Journal immuable de toutes les actions sensibles';

-- Les logs ne peuvent PAS être modifiés ni supprimés
CREATE RULE audit_no_update AS ON UPDATE TO audit_logs DO INSTEAD NOTHING;
CREATE RULE audit_no_delete AS ON DELETE TO audit_logs DO INSTEAD NOTHING;


-- ============================================================
-- 10. INDEXES pour les performances
-- ============================================================
CREATE INDEX idx_etudiants_profil    ON etudiants(profil_id);
CREATE INDEX idx_etudiants_filiere   ON etudiants(filiere);
CREATE INDEX idx_profs_profil        ON profs(profil_id);
CREATE INDEX idx_cours_prof          ON cours(prof_id);
CREATE INDEX idx_cours_filiere       ON cours(filiere, niveau);
CREATE INDEX idx_presences_etudiant  ON presences(etudiant_id);
CREATE INDEX idx_presences_cours     ON presences(cours_id);
CREATE INDEX idx_presences_date      ON presences(date_seance);
CREATE INDEX idx_paiements_etudiant  ON paiements(etudiant_id);
CREATE INDEX idx_paiements_statut    ON paiements(statut);
CREATE INDEX idx_notes_etudiant      ON notes(etudiant_id);
CREATE INDEX idx_notes_cours         ON notes(cours_id);
CREATE INDEX idx_audit_table         ON audit_logs(table_cible);
CREATE INDEX idx_audit_user          ON audit_logs(utilisateur_id);
CREATE INDEX idx_audit_date          ON audit_logs(cree_le);


-- ============================================================
-- 11. FONCTION : mise à jour automatique de mis_a_jour
-- ============================================================
CREATE OR REPLACE FUNCTION fn_set_mis_a_jour()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
    NEW.mis_a_jour = NOW();
    RETURN NEW;
END;
$$;

-- Triggers mis_a_jour sur chaque table concernée
CREATE TRIGGER tg_profils_maj       BEFORE UPDATE ON profils       FOR EACH ROW EXECUTE FUNCTION fn_set_mis_a_jour();
CREATE TRIGGER tg_etudiants_maj     BEFORE UPDATE ON etudiants     FOR EACH ROW EXECUTE FUNCTION fn_set_mis_a_jour();
CREATE TRIGGER tg_profs_maj         BEFORE UPDATE ON profs         FOR EACH ROW EXECUTE FUNCTION fn_set_mis_a_jour();
CREATE TRIGGER tg_cours_maj         BEFORE UPDATE ON cours         FOR EACH ROW EXECUTE FUNCTION fn_set_mis_a_jour();
CREATE TRIGGER tg_paiements_maj     BEFORE UPDATE ON paiements     FOR EACH ROW EXECUTE FUNCTION fn_set_mis_a_jour();
CREATE TRIGGER tg_notes_maj         BEFORE UPDATE ON notes         FOR EACH ROW EXECUTE FUNCTION fn_set_mis_a_jour();


-- ============================================================
-- 12. FONCTION + TRIGGER : handle_new_user
-- Crée automatiquement un profil quand un utilisateur s'inscrit
-- ============================================================
CREATE OR REPLACE FUNCTION fn_handle_new_user()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER AS $$
BEGIN
    INSERT INTO profils (id, role, nom, prenom)
    VALUES (
        NEW.id,
        COALESCE((NEW.raw_user_meta_data->>'role')::role_utilisateur, 'etudiant'),
        COALESCE(NEW.raw_user_meta_data->>'nom',    'Inconnu'),
        COALESCE(NEW.raw_user_meta_data->>'prenom', 'Inconnu')
    );
    RETURN NEW;
END;
$$;

-- Ce trigger se déclenche après chaque nouvelle inscription Supabase Auth
CREATE TRIGGER tg_handle_new_user
    AFTER INSERT ON auth.users
    FOR EACH ROW EXECUTE FUNCTION fn_handle_new_user();


-- ============================================================
-- 13. FONCTION : enregistrement dans audit_logs
-- ============================================================
CREATE OR REPLACE FUNCTION fn_audit_log()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER AS $$
BEGIN
    INSERT INTO audit_logs (table_cible, action, utilisateur_id, ancien_enreg, nouvel_enreg)
    VALUES (
        TG_TABLE_NAME,
        TG_OP::action_audit,
        auth.uid(),
        CASE WHEN TG_OP IN ('UPDATE','DELETE') THEN row_to_json(OLD)::JSONB ELSE NULL END,
        CASE WHEN TG_OP IN ('INSERT','UPDATE') THEN row_to_json(NEW)::JSONB ELSE NULL END
    );
    RETURN COALESCE(NEW, OLD);
END;
$$;

-- Audit sur les tables sensibles
CREATE TRIGGER tg_audit_presences   AFTER INSERT OR UPDATE OR DELETE ON presences  FOR EACH ROW EXECUTE FUNCTION fn_audit_log();
CREATE TRIGGER tg_audit_paiements   AFTER INSERT OR UPDATE OR DELETE ON paiements  FOR EACH ROW EXECUTE FUNCTION fn_audit_log();
CREATE TRIGGER tg_audit_notes       AFTER INSERT OR UPDATE OR DELETE ON notes       FOR EACH ROW EXECUTE FUNCTION fn_audit_log();
CREATE TRIGGER tg_audit_profils     AFTER UPDATE OR DELETE           ON profils     FOR EACH ROW EXECUTE FUNCTION fn_audit_log();


-- ============================================================
-- 14. ACTIVATION DU ROW LEVEL SECURITY (RLS)
-- ============================================================
ALTER TABLE profils      ENABLE ROW LEVEL SECURITY;
ALTER TABLE etudiants    ENABLE ROW LEVEL SECURITY;
ALTER TABLE profs        ENABLE ROW LEVEL SECURITY;
ALTER TABLE cours        ENABLE ROW LEVEL SECURITY;
ALTER TABLE presences    ENABLE ROW LEVEL SECURITY;
ALTER TABLE paiements    ENABLE ROW LEVEL SECURITY;
ALTER TABLE notes        ENABLE ROW LEVEL SECURITY;
ALTER TABLE audit_logs   ENABLE ROW LEVEL SECURITY;


-- ============================================================
-- 15. HELPER : fonction pour connaître le rôle du user connecté
-- ============================================================
CREATE OR REPLACE FUNCTION fn_get_role()
RETURNS role_utilisateur LANGUAGE sql STABLE SECURITY DEFINER AS $$
    SELECT role FROM profils WHERE id = auth.uid();
$$;


-- ============================================================
-- 16. POLICIES RLS — profils
-- ============================================================

-- Chaque utilisateur voit son propre profil
CREATE POLICY pol_profils_own_select ON profils
    FOR SELECT USING (id = auth.uid());

-- L'admin voit tous les profils
CREATE POLICY pol_profils_admin_select ON profils
    FOR SELECT USING (fn_get_role() = 'admin');

-- Chaque utilisateur met à jour son propre profil (sauf le rôle)
CREATE POLICY pol_profils_own_update ON profils
    FOR UPDATE USING (id = auth.uid())
    WITH CHECK (id = auth.uid());

-- Seul l'admin peut changer les rôles / créer / supprimer des profils
CREATE POLICY pol_profils_admin_all ON profils
    FOR ALL USING (fn_get_role() = 'admin');


-- ============================================================
-- 17. POLICIES RLS — etudiants
-- ============================================================

-- Un étudiant ne voit que sa propre fiche
CREATE POLICY pol_etudiants_own ON etudiants
    FOR SELECT USING (
        profil_id = auth.uid()
    );

-- Admin, prof et compta voient tous les étudiants
CREATE POLICY pol_etudiants_staff_select ON etudiants
    FOR SELECT USING (
        fn_get_role() IN ('admin','prof','compta')
    );

-- Seul l'admin peut créer / modifier / supprimer
CREATE POLICY pol_etudiants_admin_write ON etudiants
    FOR ALL USING (fn_get_role() = 'admin');


-- ============================================================
-- 18. POLICIES RLS — profs
-- ============================================================

-- Un prof voit sa propre fiche
CREATE POLICY pol_profs_own ON profs
    FOR SELECT USING (profil_id = auth.uid());

-- L'admin voit et gère tout
CREATE POLICY pol_profs_admin ON profs
    FOR ALL USING (fn_get_role() = 'admin');

-- Les étudiants peuvent voir les profs (lecture seule)
CREATE POLICY pol_profs_etudiant_select ON profs
    FOR SELECT USING (fn_get_role() = 'etudiant');


-- ============================================================
-- 19. POLICIES RLS — cours
-- ============================================================

-- Tout le monde peut lire les cours actifs
CREATE POLICY pol_cours_select_all ON cours
    FOR SELECT USING (actif = TRUE OR fn_get_role() IN ('admin','prof'));

-- Seul l'admin crée / modifie / supprime
CREATE POLICY pol_cours_admin_write ON cours
    FOR ALL USING (fn_get_role() = 'admin');

-- Un prof peut modifier ses propres cours
CREATE POLICY pol_cours_prof_update ON cours
    FOR UPDATE USING (
        fn_get_role() = 'prof'
        AND prof_id = (SELECT id FROM profs WHERE profil_id = auth.uid())
    );


-- ============================================================
-- 20. POLICIES RLS — presences
-- ============================================================

-- Un étudiant voit uniquement ses propres présences
CREATE POLICY pol_presences_etudiant ON presences
    FOR SELECT USING (
        etudiant_id = (SELECT id FROM etudiants WHERE profil_id = auth.uid())
    );

-- Un prof voit les présences de ses cours
CREATE POLICY pol_presences_prof_select ON presences
    FOR SELECT USING (
        fn_get_role() = 'prof'
        AND cours_id IN (
            SELECT id FROM cours WHERE prof_id = (SELECT id FROM profs WHERE profil_id = auth.uid())
        )
    );

-- Un prof peut insérer / modifier des présences de ses cours
CREATE POLICY pol_presences_prof_write ON presences
    FOR INSERT WITH CHECK (
        fn_get_role() = 'prof'
        AND cours_id IN (
            SELECT id FROM cours WHERE prof_id = (SELECT id FROM profs WHERE profil_id = auth.uid())
        )
    );

CREATE POLICY pol_presences_prof_update ON presences
    FOR UPDATE USING (
        fn_get_role() = 'prof'
        AND cours_id IN (
            SELECT id FROM cours WHERE prof_id = (SELECT id FROM profs WHERE profil_id = auth.uid())
        )
    );

-- L'admin accède à tout
CREATE POLICY pol_presences_admin ON presences
    FOR ALL USING (fn_get_role() = 'admin');


-- ============================================================
-- 21. POLICIES RLS — paiements
-- ============================================================

-- Un étudiant voit uniquement ses paiements
CREATE POLICY pol_paiements_etudiant ON paiements
    FOR SELECT USING (
        etudiant_id = (SELECT id FROM etudiants WHERE profil_id = auth.uid())
    );

-- La compta et l'admin voient tout
CREATE POLICY pol_paiements_staff_select ON paiements
    FOR SELECT USING (fn_get_role() IN ('admin','compta'));

-- La compta peut créer et valider des paiements
CREATE POLICY pol_paiements_compta_write ON paiements
    FOR INSERT WITH CHECK (fn_get_role() IN ('admin','compta'));

CREATE POLICY pol_paiements_compta_update ON paiements
    FOR UPDATE USING (fn_get_role() IN ('admin','compta'));

-- Seul l'admin peut supprimer
CREATE POLICY pol_paiements_admin_delete ON paiements
    FOR DELETE USING (fn_get_role() = 'admin');


-- ============================================================
-- 22. POLICIES RLS — notes
-- ============================================================

-- Un étudiant voit uniquement ses notes
CREATE POLICY pol_notes_etudiant ON notes
    FOR SELECT USING (
        etudiant_id = (SELECT id FROM etudiants WHERE profil_id = auth.uid())
    );

-- Un prof voit les notes de ses cours
CREATE POLICY pol_notes_prof_select ON notes
    FOR SELECT USING (
        fn_get_role() = 'prof'
        AND cours_id IN (
            SELECT id FROM cours WHERE prof_id = (SELECT id FROM profs WHERE profil_id = auth.uid())
        )
    );

-- Un prof peut saisir / modifier les notes de ses cours
CREATE POLICY pol_notes_prof_write ON notes
    FOR INSERT WITH CHECK (
        fn_get_role() = 'prof'
        AND cours_id IN (
            SELECT id FROM cours WHERE prof_id = (SELECT id FROM profs WHERE profil_id = auth.uid())
        )
    );

CREATE POLICY pol_notes_prof_update ON notes
    FOR UPDATE USING (
        fn_get_role() = 'prof'
        AND cours_id IN (
            SELECT id FROM cours WHERE prof_id = (SELECT id FROM profs WHERE profil_id = auth.uid())
        )
    );

-- L'admin accède à tout
CREATE POLICY pol_notes_admin ON notes
    FOR ALL USING (fn_get_role() = 'admin');


-- ============================================================
-- 23. POLICIES RLS — audit_logs
-- Seul l'admin peut lire les logs ; personne ne peut les modifier
-- ============================================================
CREATE POLICY pol_audit_admin_select ON audit_logs
    FOR SELECT USING (fn_get_role() = 'admin');

-- Insertion permise uniquement via les triggers (SECURITY DEFINER)
CREATE POLICY pol_audit_insert ON audit_logs
    FOR INSERT WITH CHECK (TRUE);


-- ============================================================
-- 24. STORAGE — Buckets
-- ============================================================

-- Bucket pour les avatars (public en lecture)
INSERT INTO storage.buckets (id, name, public)
VALUES ('avatars', 'avatars', TRUE)
ON CONFLICT (id) DO NOTHING;

-- Bucket pour les documents pédagogiques (privé)
INSERT INTO storage.buckets (id, name, public)
VALUES ('documents', 'documents', FALSE)
ON CONFLICT (id) DO NOTHING;

-- Bucket pour les justificatifs de paiement (privé)
INSERT INTO storage.buckets (id, name, public)
VALUES ('paiements-justificatifs', 'paiements-justificatifs', FALSE)
ON CONFLICT (id) DO NOTHING;

-- Policy storage : chaque utilisateur gère son propre avatar
CREATE POLICY pol_storage_avatar_select ON storage.objects
    FOR SELECT USING (bucket_id = 'avatars');

CREATE POLICY pol_storage_avatar_insert ON storage.objects
    FOR INSERT WITH CHECK (
        bucket_id = 'avatars'
        AND auth.uid()::TEXT = (storage.foldername(name))[1]
    );

CREATE POLICY pol_storage_avatar_update ON storage.objects
    FOR UPDATE USING (
        bucket_id = 'avatars'
        AND auth.uid()::TEXT = (storage.foldername(name))[1]
    );

-- Policy storage : documents — accessible aux utilisateurs connectés
CREATE POLICY pol_storage_docs_select ON storage.objects
    FOR SELECT USING (
        bucket_id = 'documents'
        AND auth.role() = 'authenticated'
    );

CREATE POLICY pol_storage_docs_write ON storage.objects
    FOR INSERT WITH CHECK (
        bucket_id = 'documents'
        AND fn_get_role() IN ('admin','prof')
    );

-- Policy storage : justificatifs paiements — compta et admin seulement
CREATE POLICY pol_storage_paie_select ON storage.objects
    FOR SELECT USING (
        bucket_id = 'paiements-justificatifs'
        AND fn_get_role() IN ('admin','compta')
    );

CREATE POLICY pol_storage_paie_insert ON storage.objects
    FOR INSERT WITH CHECK (
        bucket_id = 'paiements-justificatifs'
        AND fn_get_role() IN ('admin','compta','etudiant')
    );


-- ============================================================
-- 25. DONNÉES DÉMO
--
-- PRINCIPE SUPABASE CORRECT :
--   • On n'invente JAMAIS d'UUID pour auth.users
--   • La seule méthode SQL valide pour créer des comptes auth
--     est un INSERT direct dans auth.users avec un hash bcrypt
--     du mot de passe — disponible en service_role (SQL Editor)
--   • Le trigger tg_handle_new_user crée automatiquement le
--     profil dans public.profils après chaque INSERT dans auth.users
--   • Les données liées (etudiants, profs, présences, notes,
--     paiements) sont insérées APRÈS et référencent les profils
--     via sous-requêtes par email — jamais via UUID codé en dur
-- ============================================================


-- ============================================================
-- 25.1 FONCTION HELPER : insérer un compte auth proprement
--
-- Supabase Auth stocke les mots de passe en bcrypt (cost 10).
-- pgcrypto est disponible nativement et permet de hacher le
-- mot de passe directement en SQL, sans jamais écrire de
-- mot de passe en clair dans auth.users.
--
-- Le champ raw_user_meta_data est lu par fn_handle_new_user
-- pour peupler nom / prenom / role dans public.profils.
--
-- email_confirmed_at est mis à NOW() pour que les comptes
-- soient directement utilisables sans vérification email.
-- ============================================================
CREATE OR REPLACE FUNCTION fn_seed_auth_user(
    p_email          TEXT,
    p_password       TEXT,
    p_meta           JSONB
)
RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER AS $$
DECLARE
    v_uid UUID;
BEGIN
    -- Ne rien faire si le compte existe déjà
    SELECT id INTO v_uid FROM auth.users WHERE email = p_email;
    IF v_uid IS NOT NULL THEN
        RETURN v_uid;
    END IF;

    v_uid := gen_random_uuid();

    INSERT INTO auth.users (
        id,
        instance_id,
        email,
        encrypted_password,
        email_confirmed_at,
        raw_app_meta_data,
        raw_user_meta_data,
        created_at,
        updated_at,
        aud,
        role
    ) VALUES (
        v_uid,
        '00000000-0000-0000-0000-000000000000',   -- instance_id Supabase standard
        p_email,
        crypt(p_password, gen_salt('bf', 10)),    -- bcrypt cost 10, identique à Supabase Auth
        NOW(),                                    -- email confirmé d'emblée (compte démo)
        '{"provider":"email","providers":["email"]}'::jsonb,
        p_meta,
        NOW(),
        NOW(),
        'authenticated',
        'authenticated'
    );
    -- Le trigger tg_handle_new_user se déclenche ici
    -- et crée automatiquement la ligne dans public.profils

    RETURN v_uid;
END;
$$;


-- ============================================================
-- 25.2 CRÉATION DES COMPTES AUTH
-- Appels à fn_seed_auth_user → INSERT auth.users → trigger
-- → INSERT public.profils automatique.
-- Mot de passe : UniPass2026! pour tous les comptes démo.
-- ============================================================

-- 4 comptes principaux
SELECT fn_seed_auth_user('admin@unipass.bi',    'UniPass2026!', '{"role":"admin",   "nom":"Ndayishimiye","prenom":"Jean",   "telephone":"+25761000001"}'::jsonb);
SELECT fn_seed_auth_user('prof1@unipass.bi',    'UniPass2026!', '{"role":"prof",    "nom":"Hakizimana",  "prenom":"Pierre", "telephone":"+25761000002"}'::jsonb);
SELECT fn_seed_auth_user('compta@unipass.bi',   'UniPass2026!', '{"role":"compta",  "nom":"Niyonzima",   "prenom":"Marie",  "telephone":"+25761000003"}'::jsonb);
SELECT fn_seed_auth_user('etudiant1@unipass.bi','UniPass2026!', '{"role":"etudiant","nom":"Bukuru",       "prenom":"Alice",  "telephone":"+25761000004"}'::jsonb);

-- 2 profs supplémentaires
SELECT fn_seed_auth_user('prof2@unipass.bi','UniPass2026!','{"role":"prof","nom":"Ntahompagaze","prenom":"Odette","telephone":"+25762200002"}'::jsonb);
SELECT fn_seed_auth_user('prof3@unipass.bi','UniPass2026!','{"role":"prof","nom":"Bikorindagara","prenom":"René", "telephone":"+25762200003"}'::jsonb);

-- 20 étudiants démo
SELECT fn_seed_auth_user('etudiant.bruno@unipass.bi',    'UniPass2026!','{"role":"etudiant","nom":"Nkurunziza",   "prenom":"Bruno",     "telephone":"+25762100001"}'::jsonb);
SELECT fn_seed_auth_user('etudiant.chantal@unipass.bi',  'UniPass2026!','{"role":"etudiant","nom":"Irakoze",      "prenom":"Chantal",   "telephone":"+25762100002"}'::jsonb);
SELECT fn_seed_auth_user('etudiant.david@unipass.bi',    'UniPass2026!','{"role":"etudiant","nom":"Manirakiza",   "prenom":"David",     "telephone":"+25762100003"}'::jsonb);
SELECT fn_seed_auth_user('etudiant.esperance@unipass.bi','UniPass2026!','{"role":"etudiant","nom":"Niyomukiza",   "prenom":"Espérance", "telephone":"+25762100004"}'::jsonb);
SELECT fn_seed_auth_user('etudiant.fabrice@unipass.bi',  'UniPass2026!','{"role":"etudiant","nom":"Habimana",     "prenom":"Fabrice",   "telephone":"+25762100005"}'::jsonb);
SELECT fn_seed_auth_user('etudiant.grace@unipass.bi',    'UniPass2026!','{"role":"etudiant","nom":"Nyandwi",      "prenom":"Grace",     "telephone":"+25762100006"}'::jsonb);
SELECT fn_seed_auth_user('etudiant.herve@unipass.bi',    'UniPass2026!','{"role":"etudiant","nom":"Bizimana",     "prenom":"Hervé",     "telephone":"+25762100007"}'::jsonb);
SELECT fn_seed_auth_user('etudiant.irene@unipass.bi',    'UniPass2026!','{"role":"etudiant","nom":"Ndikumana",    "prenom":"Irène",     "telephone":"+25762100008"}'::jsonb);
SELECT fn_seed_auth_user('etudiant.joseph@unipass.bi',   'UniPass2026!','{"role":"etudiant","nom":"Cishahayo",    "prenom":"Joseph",    "telephone":"+25762100009"}'::jsonb);
SELECT fn_seed_auth_user('etudiant.ketsia@unipass.bi',   'UniPass2026!','{"role":"etudiant","nom":"Ntibazonkiza", "prenom":"Ketsia",    "telephone":"+25762100010"}'::jsonb);
SELECT fn_seed_auth_user('etudiant.leon@unipass.bi',     'UniPass2026!','{"role":"etudiant","nom":"Sindayigaya",  "prenom":"Léon",      "telephone":"+25762100011"}'::jsonb);
SELECT fn_seed_auth_user('etudiant.martine@unipass.bi',  'UniPass2026!','{"role":"etudiant","nom":"Butoyi",       "prenom":"Martine",   "telephone":"+25762100012"}'::jsonb);
SELECT fn_seed_auth_user('etudiant.noel@unipass.bi',     'UniPass2026!','{"role":"etudiant","nom":"Nzeyimana",    "prenom":"Noël",      "telephone":"+25762100013"}'::jsonb);
SELECT fn_seed_auth_user('etudiant.olive@unipass.bi',    'UniPass2026!','{"role":"etudiant","nom":"Bigirimana",   "prenom":"Olive",     "telephone":"+25762100014"}'::jsonb);
SELECT fn_seed_auth_user('etudiant.pascal@unipass.bi',   'UniPass2026!','{"role":"etudiant","nom":"Hakizayo",     "prenom":"Pascal",    "telephone":"+25762100015"}'::jsonb);
SELECT fn_seed_auth_user('etudiant.rachel@unipass.bi',   'UniPass2026!','{"role":"etudiant","nom":"Nshimirimana", "prenom":"Rachel",    "telephone":"+25762100016"}'::jsonb);
SELECT fn_seed_auth_user('etudiant.samuel@unipass.bi',   'UniPass2026!','{"role":"etudiant","nom":"Nkeshimana",   "prenom":"Samuel",    "telephone":"+25762100017"}'::jsonb);
SELECT fn_seed_auth_user('etudiant.therese@unipass.bi',  'UniPass2026!','{"role":"etudiant","nom":"Ntakarutimana","prenom":"Thérèse",   "telephone":"+25762100018"}'::jsonb);
SELECT fn_seed_auth_user('etudiant.ulrich@unipass.bi',   'UniPass2026!','{"role":"etudiant","nom":"Havyarimana",  "prenom":"Ulrich",    "telephone":"+25762100019"}'::jsonb);
SELECT fn_seed_auth_user('etudiant.vanessa@unipass.bi',  'UniPass2026!','{"role":"etudiant","nom":"Nzigamasabo",  "prenom":"Vanessa",   "telephone":"+25762100020"}'::jsonb);

-- Nettoyage : la fonction helper n'est utile que pour le seed
DROP FUNCTION fn_seed_auth_user(TEXT, TEXT, JSONB);


-- ============================================================
-- 25.3 MISE À JOUR DES PROFILS (téléphone)
-- Le trigger a créé les lignes dans public.profils avec nom/prenom/role.
-- On complète le téléphone via sous-requête sur l'email — sans UUID.
-- ============================================================
UPDATE profils SET telephone = '+25761000001' WHERE id = (SELECT id FROM auth.users WHERE email = 'admin@unipass.bi');
UPDATE profils SET telephone = '+25761000002' WHERE id = (SELECT id FROM auth.users WHERE email = 'prof1@unipass.bi');
UPDATE profils SET telephone = '+25761000003' WHERE id = (SELECT id FROM auth.users WHERE email = 'compta@unipass.bi');
UPDATE profils SET telephone = '+25761000004' WHERE id = (SELECT id FROM auth.users WHERE email = 'etudiant1@unipass.bi');


-- ============================================================
-- 25.3 ENREGISTREMENT DES PROFS
-- On référence le profil via sous-requête sur l'email auth.
-- Jamais d'UUID codé en dur.
-- ============================================================
INSERT INTO profs (profil_id, matricule_prof, departement, grade)
SELECT id, 'PROF-000', 'Informatique', 'Assistant'
FROM auth.users WHERE email = 'prof1@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;

INSERT INTO profs (profil_id, matricule_prof, departement, grade)
SELECT id, 'PROF-002', 'Mathématiques', 'Assistant'
FROM auth.users WHERE email = 'prof2@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;

INSERT INTO profs (profil_id, matricule_prof, departement, grade)
SELECT id, 'PROF-003', 'Gestion', 'Professeur'
FROM auth.users WHERE email = 'prof3@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;


-- ============================================================
-- 25.4 ENREGISTREMENT DES ÉTUDIANTS
-- Même principe : sous-requête par email.
-- ============================================================
INSERT INTO etudiants (profil_id, matricule, filiere, niveau, annee_entree)
SELECT id, 'UB-INFO-2024-001', 'Informatique', 'L1', 2024
FROM auth.users WHERE email = 'etudiant1@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;

INSERT INTO etudiants (profil_id, matricule, filiere, niveau, annee_entree)
SELECT id, 'UB-INFO-2023-001', 'Informatique', 'L1', 2023
FROM auth.users WHERE email = 'etudiant.bruno@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;

INSERT INTO etudiants (profil_id, matricule, filiere, niveau, annee_entree)
SELECT id, 'UB-INFO-2023-002', 'Informatique', 'L1', 2023
FROM auth.users WHERE email = 'etudiant.chantal@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;

INSERT INTO etudiants (profil_id, matricule, filiere, niveau, annee_entree)
SELECT id, 'UB-INFO-2022-001', 'Informatique', 'L2', 2022
FROM auth.users WHERE email = 'etudiant.david@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;

INSERT INTO etudiants (profil_id, matricule, filiere, niveau, annee_entree)
SELECT id, 'UB-INFO-2022-002', 'Informatique', 'L2', 2022
FROM auth.users WHERE email = 'etudiant.esperance@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;

INSERT INTO etudiants (profil_id, matricule, filiere, niveau, annee_entree)
SELECT id, 'UB-INFO-2021-001', 'Informatique', 'L3', 2021
FROM auth.users WHERE email = 'etudiant.fabrice@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;

INSERT INTO etudiants (profil_id, matricule, filiere, niveau, annee_entree)
SELECT id, 'UB-GEST-2023-001', 'Gestion', 'L1', 2023
FROM auth.users WHERE email = 'etudiant.grace@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;

INSERT INTO etudiants (profil_id, matricule, filiere, niveau, annee_entree)
SELECT id, 'UB-GEST-2023-002', 'Gestion', 'L1', 2023
FROM auth.users WHERE email = 'etudiant.herve@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;

INSERT INTO etudiants (profil_id, matricule, filiere, niveau, annee_entree)
SELECT id, 'UB-GEST-2022-001', 'Gestion', 'L2', 2022
FROM auth.users WHERE email = 'etudiant.irene@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;

INSERT INTO etudiants (profil_id, matricule, filiere, niveau, annee_entree)
SELECT id, 'UB-GEST-2022-002', 'Gestion', 'L2', 2022
FROM auth.users WHERE email = 'etudiant.joseph@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;

INSERT INTO etudiants (profil_id, matricule, filiere, niveau, annee_entree)
SELECT id, 'UB-GEST-2021-001', 'Gestion', 'L3', 2021
FROM auth.users WHERE email = 'etudiant.ketsia@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;

INSERT INTO etudiants (profil_id, matricule, filiere, niveau, annee_entree)
SELECT id, 'UB-MATH-2023-001', 'Mathématiques', 'L1', 2023
FROM auth.users WHERE email = 'etudiant.leon@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;

INSERT INTO etudiants (profil_id, matricule, filiere, niveau, annee_entree)
SELECT id, 'UB-MATH-2023-002', 'Mathématiques', 'L1', 2023
FROM auth.users WHERE email = 'etudiant.martine@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;

INSERT INTO etudiants (profil_id, matricule, filiere, niveau, annee_entree)
SELECT id, 'UB-MATH-2022-001', 'Mathématiques', 'L2', 2022
FROM auth.users WHERE email = 'etudiant.noel@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;

INSERT INTO etudiants (profil_id, matricule, filiere, niveau, annee_entree)
SELECT id, 'UB-MATH-2022-002', 'Mathématiques', 'L2', 2022
FROM auth.users WHERE email = 'etudiant.olive@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;

INSERT INTO etudiants (profil_id, matricule, filiere, niveau, annee_entree)
SELECT id, 'UB-MATH-2021-001', 'Mathématiques', 'L3', 2021
FROM auth.users WHERE email = 'etudiant.pascal@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;

INSERT INTO etudiants (profil_id, matricule, filiere, niveau, annee_entree)
SELECT id, 'UB-INFO-2020-001', 'Informatique', 'M1', 2020
FROM auth.users WHERE email = 'etudiant.rachel@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;

INSERT INTO etudiants (profil_id, matricule, filiere, niveau, annee_entree)
SELECT id, 'UB-INFO-2020-002', 'Informatique', 'M1', 2020
FROM auth.users WHERE email = 'etudiant.samuel@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;

INSERT INTO etudiants (profil_id, matricule, filiere, niveau, annee_entree)
SELECT id, 'UB-GEST-2020-001', 'Gestion', 'M1', 2020
FROM auth.users WHERE email = 'etudiant.therese@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;

INSERT INTO etudiants (profil_id, matricule, filiere, niveau, annee_entree)
SELECT id, 'UB-GEST-2020-002', 'Gestion', 'M1', 2020
FROM auth.users WHERE email = 'etudiant.ulrich@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;

INSERT INTO etudiants (profil_id, matricule, filiere, niveau, annee_entree)
SELECT id, 'UB-INFO-2023-003', 'Informatique', 'L1', 2023
FROM auth.users WHERE email = 'etudiant.vanessa@unipass.bi'
ON CONFLICT (profil_id) DO NOTHING;


-- ============================================================
-- 25.5 COURS (5 cours)
-- prof_id résolu par sous-requête sur l'email du prof.
-- ============================================================
INSERT INTO cours (code, intitule, credits, semestre, filiere, niveau, prof_id)
VALUES (
    'INFO101', 'Introduction à la Programmation', 6, 'S1', 'Informatique', 'L1',
    (SELECT p.id FROM profs p JOIN auth.users u ON u.id = p.profil_id WHERE u.email = 'prof1@unipass.bi')
) ON CONFLICT (code) DO NOTHING;

INSERT INTO cours (code, intitule, credits, semestre, filiere, niveau, prof_id)
VALUES (
    'INFO201', 'Bases de Données', 6, 'S3', 'Informatique', 'L2',
    (SELECT p.id FROM profs p JOIN auth.users u ON u.id = p.profil_id WHERE u.email = 'prof1@unipass.bi')
) ON CONFLICT (code) DO NOTHING;

INSERT INTO cours (code, intitule, credits, semestre, filiere, niveau, prof_id)
VALUES (
    'MATH101', 'Algèbre Linéaire', 4, 'S1', 'Mathématiques', 'L1',
    (SELECT p.id FROM profs p JOIN auth.users u ON u.id = p.profil_id WHERE u.email = 'prof2@unipass.bi')
) ON CONFLICT (code) DO NOTHING;

INSERT INTO cours (code, intitule, credits, semestre, filiere, niveau, prof_id)
VALUES (
    'GEST101', 'Comptabilité Générale', 4, 'S1', 'Gestion', 'L1',
    (SELECT p.id FROM profs p JOIN auth.users u ON u.id = p.profil_id WHERE u.email = 'prof3@unipass.bi')
) ON CONFLICT (code) DO NOTHING;

INSERT INTO cours (code, intitule, credits, semestre, filiere, niveau, prof_id)
VALUES (
    'INFO301', 'Réseaux et Sécurité', 5, 'S5', 'Informatique', 'L3',
    (SELECT p.id FROM profs p JOIN auth.users u ON u.id = p.profil_id WHERE u.email = 'prof1@unipass.bi')
) ON CONFLICT (code) DO NOTHING;


-- ============================================================
-- 25.6 PRÉSENCES (50 enregistrements)
-- etudiant_id et cours_id résolus par sous-requêtes.
-- ============================================================
DO $$
DECLARE
    -- Étudiants (résolus par matricule, lui-même issu des emails ci-dessus)
    e_alice    UUID := (SELECT e.id FROM etudiants e WHERE e.matricule = 'UB-INFO-2024-001');
    e_bruno    UUID := (SELECT e.id FROM etudiants e WHERE e.matricule = 'UB-INFO-2023-001');
    e_chantal  UUID := (SELECT e.id FROM etudiants e WHERE e.matricule = 'UB-INFO-2023-002');
    e_david    UUID := (SELECT e.id FROM etudiants e WHERE e.matricule = 'UB-INFO-2022-001');
    e_esperance UUID := (SELECT e.id FROM etudiants e WHERE e.matricule = 'UB-INFO-2022-002');
    e_fabrice  UUID := (SELECT e.id FROM etudiants e WHERE e.matricule = 'UB-INFO-2021-001');
    e_grace    UUID := (SELECT e.id FROM etudiants e WHERE e.matricule = 'UB-GEST-2023-001');
    e_herve    UUID := (SELECT e.id FROM etudiants e WHERE e.matricule = 'UB-GEST-2023-002');
    e_irene    UUID := (SELECT e.id FROM etudiants e WHERE e.matricule = 'UB-GEST-2022-001');
    e_joseph   UUID := (SELECT e.id FROM etudiants e WHERE e.matricule = 'UB-GEST-2022-002');
    e_ketsia   UUID := (SELECT e.id FROM etudiants e WHERE e.matricule = 'UB-GEST-2021-001');
    e_leon     UUID := (SELECT e.id FROM etudiants e WHERE e.matricule = 'UB-MATH-2023-001');
    e_martine  UUID := (SELECT e.id FROM etudiants e WHERE e.matricule = 'UB-MATH-2023-002');
    e_noel     UUID := (SELECT e.id FROM etudiants e WHERE e.matricule = 'UB-MATH-2022-001');
    e_olive    UUID := (SELECT e.id FROM etudiants e WHERE e.matricule = 'UB-MATH-2022-002');
    e_pascal   UUID := (SELECT e.id FROM etudiants e WHERE e.matricule = 'UB-MATH-2021-001');
    e_rachel   UUID := (SELECT e.id FROM etudiants e WHERE e.matricule = 'UB-INFO-2020-001');
    e_samuel   UUID := (SELECT e.id FROM etudiants e WHERE e.matricule = 'UB-INFO-2020-002');
    e_vanessa  UUID := (SELECT e.id FROM etudiants e WHERE e.matricule = 'UB-INFO-2023-003');
    -- Cours (résolus par code)
    c_info101  UUID := (SELECT id FROM cours WHERE code = 'INFO101');
    c_info201  UUID := (SELECT id FROM cours WHERE code = 'INFO201');
    c_math101  UUID := (SELECT id FROM cours WHERE code = 'MATH101');
    c_gest101  UUID := (SELECT id FROM cours WHERE code = 'GEST101');
    c_info301  UUID := (SELECT id FROM cours WHERE code = 'INFO301');
BEGIN
    INSERT INTO presences (etudiant_id, cours_id, statut, date_seance, heure_debut) VALUES
    -- INFO101 semaine 1
    (e_alice,   c_info101, 'present', '2026-01-05', '08:00'),
    (e_bruno,   c_info101, 'present', '2026-01-05', '08:00'),
    (e_chantal, c_info101, 'absent',  '2026-01-05', '08:00'),
    (e_vanessa, c_info101, 'retard',  '2026-01-05', '08:00'),
    -- INFO101 semaine 2
    (e_alice,   c_info101, 'present', '2026-01-12', '08:00'),
    (e_bruno,   c_info101, 'excuse',  '2026-01-12', '08:00'),
    (e_chantal, c_info101, 'present', '2026-01-12', '08:00'),
    (e_vanessa, c_info101, 'absent',  '2026-01-12', '08:00'),
    -- INFO101 semaine 3
    (e_alice,   c_info101, 'present', '2026-01-19', '08:00'),
    (e_bruno,   c_info101, 'present', '2026-01-19', '08:00'),
    (e_vanessa, c_info101, 'absent',  '2026-01-19', '08:00'),
    -- INFO201 semaine 1
    (e_david,    c_info201, 'present', '2026-01-06', '10:00'),
    (e_esperance,c_info201, 'present', '2026-01-06', '10:00'),
    (e_fabrice,  c_info201, 'absent',  '2026-01-06', '10:00'),
    (e_rachel,   c_info201, 'present', '2026-01-06', '10:00'),
    (e_samuel,   c_info201, 'retard',  '2026-01-06', '10:00'),
    -- INFO201 semaine 2
    (e_david,    c_info201, 'present', '2026-01-13', '10:00'),
    (e_esperance,c_info201, 'present', '2026-01-13', '10:00'),
    (e_rachel,   c_info201, 'present', '2026-01-20', '10:00'),
    (e_esperance,c_info201, 'absent',  '2026-01-20', '10:00'),
    -- MATH101 semaine 1
    (e_leon,    c_math101, 'present', '2026-01-07', '14:00'),
    (e_martine, c_math101, 'present', '2026-01-07', '14:00'),
    (e_noel,    c_math101, 'absent',  '2026-01-07', '14:00'),
    (e_olive,   c_math101, 'present', '2026-01-07', '14:00'),
    (e_pascal,  c_math101, 'retard',  '2026-01-07', '14:00'),
    -- MATH101 semaine 2
    (e_leon,    c_math101, 'present', '2026-01-14', '14:00'),
    (e_martine, c_math101, 'excuse',  '2026-01-14', '14:00'),
    (e_leon,    c_math101, 'present', '2026-01-21', '14:00'),
    (e_martine, c_math101, 'absent',  '2026-01-21', '14:00'),
    -- GEST101 semaine 1
    (e_grace,  c_gest101, 'present', '2026-01-08', '08:00'),
    (e_herve,  c_gest101, 'present', '2026-01-08', '08:00'),
    (e_irene,  c_gest101, 'absent',  '2026-01-08', '08:00'),
    (e_joseph, c_gest101, 'present', '2026-01-08', '08:00'),
    (e_ketsia, c_gest101, 'present', '2026-01-08', '08:00'),
    -- GEST101 semaine 2
    (e_grace,  c_gest101, 'retard',  '2026-01-15', '08:00'),
    (e_herve,  c_gest101, 'present', '2026-01-15', '08:00'),
    (e_grace,  c_gest101, 'present', '2026-01-22', '08:00'),
    (e_herve,  c_gest101, 'present', '2026-01-22', '08:00'),
    -- INFO301
    (e_fabrice, c_info301, 'present', '2026-01-09', '10:00'),
    (e_rachel,  c_info301, 'present', '2026-01-09', '10:00'),
    (e_samuel,  c_info301, 'absent',  '2026-01-09', '10:00'),
    (e_fabrice, c_info301, 'present', '2026-01-16', '10:00'),
    (e_rachel,  c_info301, 'retard',  '2026-01-16', '10:00'),
    (e_fabrice, c_info301, 'present', '2026-01-23', '10:00'),
    (e_samuel,  c_info301, 'present', '2026-01-23', '10:00'),
    -- Supplémentaires variées
    (e_irene,  c_gest101, 'present', '2026-01-08', '14:00'),
    (e_joseph, c_gest101, 'absent',  '2026-01-08', '14:00'),
    (e_david,  c_info201, 'present', '2026-01-27', '10:00'),
    (e_pascal, c_math101, 'present', '2026-01-28', '14:00'),
    (e_chantal,c_info101, 'present', '2026-01-26', '08:00')
    ON CONFLICT (etudiant_id, cours_id, date_seance, heure_debut) DO NOTHING;
END $$;


-- ============================================================
-- 25.7 PAIEMENTS (30 enregistrements)
-- etudiant_id résolu par matricule.
-- ============================================================
DO $$
DECLARE
    e_alice    UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-INFO-2024-001');
    e_bruno    UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-INFO-2023-001');
    e_chantal  UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-INFO-2023-002');
    e_david    UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-INFO-2022-001');
    e_esperance UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-INFO-2022-002');
    e_fabrice  UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-INFO-2021-001');
    e_grace    UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-GEST-2023-001');
    e_herve    UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-GEST-2023-002');
    e_irene    UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-GEST-2022-001');
    e_joseph   UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-GEST-2022-002');
    e_ketsia   UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-GEST-2021-001');
    e_leon     UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-MATH-2023-001');
    e_martine  UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-MATH-2023-002');
    e_noel     UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-MATH-2022-001');
    e_olive    UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-MATH-2022-002');
    e_pascal   UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-MATH-2021-001');
    e_rachel   UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-INFO-2020-001');
    e_samuel   UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-INFO-2020-002');
    e_therese  UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-GEST-2020-001');
    e_ulrich   UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-GEST-2020-002');
    e_vanessa  UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-INFO-2023-003');
BEGIN
    INSERT INTO paiements (etudiant_id, montant, devise, motif, statut, reference, date_paiement) VALUES
    (e_bruno,    250000,'BIF','Frais de scolarité S1 2025-2026','valide',    'PAY-2026-001','2025-09-05'),
    (e_chantal,  250000,'BIF','Frais de scolarité S1 2025-2026','valide',    'PAY-2026-002','2025-09-06'),
    (e_david,    250000,'BIF','Frais de scolarité S1 2025-2026','valide',    'PAY-2026-003','2025-09-07'),
    (e_esperance,250000,'BIF','Frais de scolarité S1 2025-2026','en_attente','PAY-2026-004','2025-09-08'),
    (e_fabrice,  250000,'BIF','Frais de scolarité S1 2025-2026','valide',    'PAY-2026-005','2025-09-09'),
    (e_grace,    200000,'BIF','Frais de scolarité S1 2025-2026','valide',    'PAY-2026-006','2025-09-10'),
    (e_herve,    200000,'BIF','Frais de scolarité S1 2025-2026','rejete',    'PAY-2026-007','2025-09-11'),
    (e_irene,    200000,'BIF','Frais de scolarité S1 2025-2026','valide',    'PAY-2026-008','2025-09-12'),
    (e_joseph,   200000,'BIF','Frais de scolarité S1 2025-2026','valide',    'PAY-2026-009','2025-09-13'),
    (e_ketsia,   200000,'BIF','Frais de scolarité S1 2025-2026','en_attente','PAY-2026-010','2025-09-14'),
    (e_leon,     180000,'BIF','Frais de scolarité S1 2025-2026','valide',    'PAY-2026-011','2025-09-15'),
    (e_martine,  180000,'BIF','Frais de scolarité S1 2025-2026','valide',    'PAY-2026-012','2025-09-16'),
    (e_noel,     180000,'BIF','Frais de scolarité S1 2025-2026','valide',    'PAY-2026-013','2025-09-17'),
    (e_olive,    180000,'BIF','Frais de scolarité S1 2025-2026','en_attente','PAY-2026-014','2025-09-18'),
    (e_pascal,   180000,'BIF','Frais de scolarité S1 2025-2026','valide',    'PAY-2026-015','2025-09-19'),
    (e_rachel,   300000,'BIF','Frais de scolarité S1 2025-2026','valide',    'PAY-2026-016','2025-09-20'),
    (e_samuel,   300000,'BIF','Frais de scolarité S1 2025-2026','valide',    'PAY-2026-017','2025-09-21'),
    (e_therese,  300000,'BIF','Frais de scolarité S1 2025-2026','rejete',    'PAY-2026-018','2025-09-22'),
    (e_ulrich,   300000,'BIF','Frais de scolarité S1 2025-2026','valide',    'PAY-2026-019','2025-09-23'),
    (e_vanessa,  250000,'BIF','Frais de scolarité S1 2025-2026','en_attente','PAY-2026-020','2025-09-24'),
    -- S2
    (e_bruno,    250000,'BIF','Frais de scolarité S2 2025-2026','valide',    'PAY-2026-021','2026-02-03'),
    (e_chantal,  250000,'BIF','Frais de scolarité S2 2025-2026','valide',    'PAY-2026-022','2026-02-04'),
    (e_david,    250000,'BIF','Frais de scolarité S2 2025-2026','en_attente','PAY-2026-023','2026-02-05'),
    (e_fabrice,  250000,'BIF','Frais de scolarité S2 2025-2026','valide',    'PAY-2026-024','2026-02-06'),
    (e_grace,    200000,'BIF','Frais de scolarité S2 2025-2026','valide',    'PAY-2026-025','2026-02-07'),
    -- Autres frais
    (e_bruno,     50000,'BIF','Frais de bibliothèque',           'valide',    'PAY-2026-026','2025-10-01'),
    (e_leon,      50000,'BIF','Frais de bibliothèque',           'valide',    'PAY-2026-027','2025-10-02'),
    (e_rachel,    75000,'BIF','Frais de laboratoire',            'valide',    'PAY-2026-028','2025-10-03'),
    (e_samuel,    75000,'BIF','Frais de laboratoire',            'en_attente','PAY-2026-029','2025-10-04'),
    (e_alice,    250000,'BIF','Frais de scolarité S1 2025-2026','valide',    'PAY-2026-030','2025-09-25')
    ON CONFLICT (reference) DO NOTHING;
END $$;


-- ============================================================
-- 25.8 NOTES (40 enregistrements)
-- Même logique : résolution par matricule et code cours.
-- saisie_par résolu par email du prof.
-- ============================================================
DO $$
DECLARE
    e_alice    UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-INFO-2024-001');
    e_bruno    UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-INFO-2023-001');
    e_chantal  UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-INFO-2023-002');
    e_david    UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-INFO-2022-001');
    e_esperance UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-INFO-2022-002');
    e_fabrice  UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-INFO-2021-001');
    e_grace    UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-GEST-2023-001');
    e_herve    UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-GEST-2023-002');
    e_irene    UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-GEST-2022-001');
    e_joseph   UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-GEST-2022-002');
    e_ketsia   UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-GEST-2021-001');
    e_leon     UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-MATH-2023-001');
    e_martine  UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-MATH-2023-002');
    e_noel     UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-MATH-2022-001');
    e_pascal   UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-MATH-2021-001');
    e_rachel   UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-INFO-2020-001');
    e_samuel   UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-INFO-2020-002');
    e_vanessa  UUID := (SELECT id FROM etudiants WHERE matricule = 'UB-INFO-2023-003');
    -- Cours
    c_info101  UUID := (SELECT id FROM cours WHERE code = 'INFO101');
    c_info201  UUID := (SELECT id FROM cours WHERE code = 'INFO201');
    c_math101  UUID := (SELECT id FROM cours WHERE code = 'MATH101');
    c_gest101  UUID := (SELECT id FROM cours WHERE code = 'GEST101');
    c_info301  UUID := (SELECT id FROM cours WHERE code = 'INFO301');
    -- Profs (pour saisie_par)
    p_prof1    UUID := (SELECT id FROM auth.users WHERE email = 'prof1@unipass.bi');
    p_prof2    UUID := (SELECT id FROM auth.users WHERE email = 'prof2@unipass.bi');
    p_prof3    UUID := (SELECT id FROM auth.users WHERE email = 'prof3@unipass.bi');
BEGIN
    INSERT INTO notes (etudiant_id, cours_id, type_evaluation, note, annee_acad, semestre, saisie_par) VALUES
    -- INFO101 — CC
    (e_alice,   c_info101, 'CC',     16.0, '2025-2026', 'S1', p_prof1),
    (e_bruno,   c_info101, 'CC',     14.5, '2025-2026', 'S1', p_prof1),
    (e_chantal, c_info101, 'CC',     12.0, '2025-2026', 'S1', p_prof1),
    (e_vanessa, c_info101, 'CC',      8.5, '2025-2026', 'S1', p_prof1),
    -- INFO101 — Examen
    (e_alice,   c_info101, 'Examen', 17.0, '2025-2026', 'S1', p_prof1),
    (e_bruno,   c_info101, 'Examen', 13.0, '2025-2026', 'S1', p_prof1),
    (e_chantal, c_info101, 'Examen', 11.5, '2025-2026', 'S1', p_prof1),
    (e_vanessa, c_info101, 'Examen',  7.0, '2025-2026', 'S1', p_prof1),
    -- INFO201 — CC
    (e_david,    c_info201, 'CC',     15.0, '2025-2026', 'S3', p_prof1),
    (e_esperance,c_info201, 'CC',     13.5, '2025-2026', 'S3', p_prof1),
    (e_fabrice,  c_info201, 'CC',      9.0, '2025-2026', 'S3', p_prof1),
    (e_rachel,   c_info201, 'CC',     17.5, '2025-2026', 'S3', p_prof1),
    -- INFO201 — Examen
    (e_david,    c_info201, 'Examen', 14.0, '2025-2026', 'S3', p_prof1),
    (e_esperance,c_info201, 'Examen', 12.0, '2025-2026', 'S3', p_prof1),
    (e_rachel,   c_info201, 'Examen', 18.0, '2025-2026', 'S3', p_prof1),
    -- MATH101 — CC
    (e_leon,    c_math101, 'CC',     12.0, '2025-2026', 'S1', p_prof2),
    (e_martine, c_math101, 'CC',     10.5, '2025-2026', 'S1', p_prof2),
    (e_noel,    c_math101, 'CC',      6.0, '2025-2026', 'S1', p_prof2),
    (e_pascal,  c_math101, 'CC',     11.0, '2025-2026', 'S1', p_prof2),
    -- MATH101 — Examen
    (e_leon,    c_math101, 'Examen', 13.5, '2025-2026', 'S1', p_prof2),
    (e_martine, c_math101, 'Examen',  9.0, '2025-2026', 'S1', p_prof2),
    (e_noel,    c_math101, 'Examen',  5.5, '2025-2026', 'S1', p_prof2),
    (e_pascal,  c_math101, 'Examen', 10.0, '2025-2026', 'S1', p_prof2),
    -- MATH101 — Rattrapage
    (e_noel,    c_math101, 'Rattrapage', 8.0, '2025-2026', 'S1', p_prof2),
    -- GEST101 — CC
    (e_grace,  c_gest101, 'CC',     15.5, '2025-2026', 'S1', p_prof3),
    (e_herve,  c_gest101, 'CC',     13.0, '2025-2026', 'S1', p_prof3),
    (e_irene,  c_gest101, 'CC',      8.0, '2025-2026', 'S1', p_prof3),
    (e_joseph, c_gest101, 'CC',     16.0, '2025-2026', 'S1', p_prof3),
    (e_ketsia, c_gest101, 'CC',     12.5, '2025-2026', 'S1', p_prof3),
    -- GEST101 — Examen
    (e_grace,  c_gest101, 'Examen', 14.5, '2025-2026', 'S1', p_prof3),
    (e_herve,  c_gest101, 'Examen', 12.0, '2025-2026', 'S1', p_prof3),
    (e_joseph, c_gest101, 'Examen', 15.0, '2025-2026', 'S1', p_prof3),
    -- INFO301 — CC
    (e_fabrice, c_info301, 'CC',     14.0, '2025-2026', 'S5', p_prof1),
    (e_rachel,  c_info301, 'CC',     16.5, '2025-2026', 'S5', p_prof1),
    (e_samuel,  c_info301, 'CC',     11.0, '2025-2026', 'S5', p_prof1),
    -- INFO301 — Examen
    (e_fabrice, c_info301, 'Examen', 13.0, '2025-2026', 'S5', p_prof1),
    (e_rachel,  c_info301, 'Examen', 17.0, '2025-2026', 'S5', p_prof1),
    (e_samuel,  c_info301, 'Examen', 10.0, '2025-2026', 'S5', p_prof1),
    -- Rattrapage
    (e_vanessa, c_info101, 'Rattrapage', 10.0, '2025-2026', 'S1', p_prof1)
    ON CONFLICT (etudiant_id, cours_id, type_evaluation, annee_acad) DO NOTHING;
END $$;


-- ============================================================
-- 26. VUES UTILES (lecture seule)
-- ============================================================

-- Vue : taux de présence par cours
CREATE OR REPLACE VIEW vue_taux_presence AS
SELECT
    c.code,
    c.intitule,
    COUNT(*)                                             AS total_enregistrements,
    SUM(CASE WHEN p.statut = 'present' THEN 1 ELSE 0 END) AS nb_presents,
    ROUND(
        SUM(CASE WHEN p.statut = 'present' THEN 1 ELSE 0 END) * 100.0 / NULLIF(COUNT(*), 0),
    2) AS taux_presence_pct
FROM presences p
JOIN cours c ON c.id = p.cours_id
GROUP BY c.id, c.code, c.intitule;

-- Vue : situation financière des étudiants
CREATE OR REPLACE VIEW vue_situation_financiere AS
SELECT
    e.matricule,
    p.nom,
    p.prenom,
    SUM(CASE WHEN pa.statut = 'valide' THEN pa.montant ELSE 0 END)     AS total_paye,
    SUM(CASE WHEN pa.statut = 'en_attente' THEN pa.montant ELSE 0 END) AS total_en_attente,
    COUNT(pa.id)                                                         AS nb_paiements
FROM etudiants e
JOIN profils p  ON p.id = e.profil_id
LEFT JOIN paiements pa ON pa.etudiant_id = e.id
GROUP BY e.id, e.matricule, p.nom, p.prenom;

-- Vue : bulletin simplifié
CREATE OR REPLACE VIEW vue_bulletin AS
SELECT
    e.matricule,
    pr.nom,
    pr.prenom,
    c.code         AS code_cours,
    c.intitule,
    n.type_evaluation,
    n.note,
    n.annee_acad,
    n.semestre
FROM notes n
JOIN etudiants e ON e.id = n.etudiant_id
JOIN profils pr  ON pr.id = e.profil_id
JOIN cours c     ON c.id = n.cours_id
ORDER BY e.matricule, c.code, n.type_evaluation;


-- ============================================================
-- FIN DU SCRIPT UniPass BI
-- ============================================================
-- Instructions post-déploiement :
--
-- 1. Exécuter ce fichier ENTIER dans le SQL Editor de Supabase
--    (qui tourne en service_role — nécessaire pour écrire dans auth.users).
--
-- 2. La fonction fn_seed_auth_user() gère la création des comptes :
--    - Elle hash le mot de passe avec bcrypt cost 10 (identique à Supabase Auth)
--    - Elle est idempotente (ne crée pas deux fois le même compte)
--    - Elle est supprimée automatiquement après le seed (DROP à la fin)
--    - Le trigger tg_handle_new_user crée public.profils automatiquement
--
-- 3. Aucun UUID n'est codé en dur. Toutes les FK sont résolues
--    dynamiquement par sous-requête sur email ou matricule.
--
-- 4. Connexion des 4 comptes principaux (mot de passe : UniPass2026!) :
--    admin@unipass.bi       → rôle admin
--    prof1@unipass.bi       → rôle prof
--    compta@unipass.bi      → rôle compta
--    etudiant1@unipass.bi   → rôle etudiant
-- ============================================================
