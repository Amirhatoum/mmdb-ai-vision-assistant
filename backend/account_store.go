package main

import (
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

func randomUUID() string {
	value := make([]byte, 16)
	if _, err := rand.Read(value); err != nil {
		panic("secure random source unavailable")
	}
	value[6] = (value[6] & 0x0f) | 0x40
	value[8] = (value[8] & 0x3f) | 0x80
	return fmt.Sprintf("%x-%x-%x-%x-%x", value[0:4], value[4:6], value[6:8], value[8:10], value[10:16])
}

// postgresAccountStore calls the SECURITY DEFINER functions from
// db/init/003_accounts.sql. Acting calls run in withUserTransaction so the
// functions see the verified subject; pre-login calls run without one.
type postgresAccountStore struct{}

func (postgresAccountStore) anonymous(ctx context.Context, operation func(pgx.Tx) error) error {
	if databasePool == nil {
		return errAccountUnavailable
	}
	transaction, err := databasePool.BeginTx(ctx, pgx.TxOptions{})
	if err != nil {
		return err
	}
	defer func() { _ = transaction.Rollback(ctx) }()
	if err := operation(transaction); err != nil {
		return err
	}
	return transaction.Commit(ctx)
}

func translateAccountError(err error) error {
	var pgErr *pgconn.PgError
	if errors.As(err, &pgErr) {
		switch pgErr.Code {
		case "23505":
			return errAccountExists
		case "42501":
			return errAccountForbidden
		case "54000":
			return errLinkCodeAttempts
		}
	}
	return err
}

func (s postgresAccountStore) Create(ctx context.Context, email, hash, role, name, language, recoveryHash string) (string, error) {
	var id string
	err := s.anonymous(ctx, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, "SELECT account_create($1,$2,$3,$4,$5,$6)::text",
			email, hash, role, name, language, recoveryHash).Scan(&id)
	})
	return id, translateAccountError(err)
}

func (s postgresAccountStore) lookup(ctx context.Context, function, email string) (*loginRecord, error) {
	var record *loginRecord
	err := s.anonymous(ctx, func(tx pgx.Tx) error {
		query := "SELECT id::text, password_hash, role, locked_until FROM account_login_lookup($1)"
		if function == "recovery" {
			query = "SELECT id::text, recovery_hash, 'user', locked_until FROM account_recovery_lookup($1)"
		}
		var item loginRecord
		err := tx.QueryRow(ctx, query, email).Scan(&item.ID, &item.PasswordHash, &item.Role, &item.LockedUntil)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil
		}
		if err != nil {
			return err
		}
		record = &item
		return nil
	})
	if err == nil && record != nil && function == "recovery" {
		// The role is needed to issue a session after recovery.
		login, lookupErr := s.lookup(ctx, "login", email)
		if lookupErr != nil {
			return nil, lookupErr
		}
		if login != nil {
			record.Role = login.Role
		}
	}
	return record, err
}

func (s postgresAccountStore) LoginLookup(ctx context.Context, email string) (*loginRecord, error) {
	return s.lookup(ctx, "login", email)
}

func (s postgresAccountStore) RecoveryLookup(ctx context.Context, email string) (*loginRecord, error) {
	return s.lookup(ctx, "recovery", email)
}

func (s postgresAccountStore) LoginResult(ctx context.Context, accountID string, success bool) error {
	return s.anonymous(ctx, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, "SELECT account_login_result($1::uuid,$2)", accountID, success)
		return err
	})
}

func (s postgresAccountStore) CreateSession(ctx context.Context, accountID, client string) (string, error) {
	var id string
	err := s.anonymous(ctx, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, "SELECT account_session_create($1::uuid,$2,$3)::text",
			accountID, client, accountSessionDays*24*3600).Scan(&id)
	})
	return id, err
}

func (s postgresAccountStore) CheckSession(ctx context.Context, sessionID, accountID string) (string, error) {
	var role *string
	err := s.anonymous(ctx, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, "SELECT account_session_check($1::uuid,$2::uuid)", sessionID, accountID).Scan(&role)
	})
	if err != nil || role == nil {
		return "", err
	}
	return *role, nil
}

func actorExec(ctx context.Context, actor, query string, args ...any) error {
	return translateAccountError(withUserTransaction(ctx, actor, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, query, args...)
		return err
	}))
}

func actorBool(ctx context.Context, actor, query string, args ...any) (bool, error) {
	var result bool
	err := withUserTransaction(ctx, actor, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, query, args...).Scan(&result)
	})
	return result, translateAccountError(err)
}

func (postgresAccountStore) RevokeSession(ctx context.Context, actor, sessionID string) error {
	return actorExec(ctx, actor, "SELECT account_session_revoke($1::uuid)", sessionID)
}

func (postgresAccountStore) Sessions(ctx context.Context, actor string) ([]accountSession, error) {
	sessions := []accountSession{}
	err := withUserTransaction(ctx, actor, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, "SELECT id::text, client, created_at, last_seen_at, expires_at FROM account_sessions_list()")
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var item accountSession
			if err := rows.Scan(&item.ID, &item.Client, &item.CreatedAt, &item.LastSeenAt, &item.ExpiresAt); err != nil {
				return err
			}
			sessions = append(sessions, item)
		}
		return rows.Err()
	})
	return sessions, err
}

func (postgresAccountStore) Get(ctx context.Context, actor string) (*Account, error) {
	var account *Account
	err := withUserTransaction(ctx, actor, func(tx pgx.Tx) error {
		var item Account
		err := tx.QueryRow(ctx, "SELECT id::text, email, role, display_name, preferred_language, created_at FROM account_get()").
			Scan(&item.ID, &item.Email, &item.Role, &item.DisplayName, &item.PreferredLanguage, &item.CreatedAt)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil
		}
		if err == nil {
			account = &item
		}
		return err
	})
	return account, err
}

func (postgresAccountStore) Update(ctx context.Context, actor, name, language string) error {
	return actorExec(ctx, actor, "SELECT account_update($1,$2)", name, language)
}

func (postgresAccountStore) PasswordHash(ctx context.Context, actor string) (string, error) {
	var hash *string
	err := withUserTransaction(ctx, actor, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, "SELECT account_password_hash()").Scan(&hash)
	})
	if err != nil || hash == nil {
		return "", err
	}
	return *hash, nil
}

func (postgresAccountStore) SetPassword(ctx context.Context, actor, hash string) error {
	return actorExec(ctx, actor, "SELECT account_password_set($1)", hash)
}

func (postgresAccountStore) SetRecovery(ctx context.Context, actor, recoveryHash string) error {
	return actorExec(ctx, actor, "SELECT account_recovery_set($1)", recoveryHash)
}

func (s postgresAccountStore) RecoveryReset(ctx context.Context, accountID, hash, recoveryHash string) error {
	return s.anonymous(ctx, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, "SELECT account_recovery_reset($1::uuid,$2,$3)", accountID, hash, recoveryHash)
		return err
	})
}

func (postgresAccountStore) CreateInvite(ctx context.Context, actor, inviteHash string, lifetime time.Duration) error {
	return actorExec(ctx, actor, "SELECT link_invite_create($1,$2)", inviteHash, int(lifetime.Seconds()))
}

func (postgresAccountStore) AcceptInvite(ctx context.Context, actor, inviteHash string) (string, error) {
	var id *string
	err := withUserTransaction(ctx, actor, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, "SELECT link_invite_accept($1)::text", inviteHash).Scan(&id)
	})
	if err != nil || id == nil {
		return "", translateAccountError(err)
	}
	return *id, nil
}

func (postgresAccountStore) SetLinkPermissions(ctx context.Context, actor, linkID string, p linkPermissions) (bool, error) {
	var ok bool
	err := withUserTransaction(ctx, actor, func(tx pgx.Tx) error {
		if err := tx.QueryRow(ctx, "SELECT link_set_permissions($1::uuid,$2,$3,$4,$5,$6,$7,$8)", linkID,
			p.ShareLocation, p.LiveLocation, p.SOSAlerts, p.AllowCalls, p.ShareMemories, p.SharePhotos,
			p.ShowActivity).Scan(&ok); err != nil || !ok {
			return err
		}
		return tx.QueryRow(ctx, "SELECT link_set_camera($1::uuid,$2)", linkID, p.ShareCamera).Scan(&ok)
	})
	return ok, translateAccountError(err)
}

func (postgresAccountStore) RejectLink(ctx context.Context, actor, linkID string) (bool, error) {
	return actorBool(ctx, actor, "SELECT link_reject($1::uuid)", linkID)
}

func (postgresAccountStore) CreateCaregiverInvite(ctx context.Context, actor, inviteHash string, lifetime time.Duration) (time.Time, error) {
	var expires time.Time
	err := withUserTransaction(ctx, actor, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, "SELECT caregiver_invite_create($1,$2)", inviteHash, int(lifetime.Seconds())).Scan(&expires)
	})
	return expires, translateAccountError(err)
}

func (postgresAccountStore) CancelCaregiverInvite(ctx context.Context, actor string) error {
	return actorExec(ctx, actor, "SELECT caregiver_invite_cancel()")
}

func (postgresAccountStore) CaregiverInviteStatus(ctx context.Context, actor string) (*time.Time, error) {
	var expires *time.Time
	err := withUserTransaction(ctx, actor, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, "SELECT caregiver_invite_status()").Scan(&expires)
	})
	return expires, translateAccountError(err)
}

func (postgresAccountStore) RedeemCaregiverInvite(ctx context.Context, actor, inviteHash string) (string, error) {
	var id *string
	err := withUserTransaction(ctx, actor, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, "SELECT caregiver_invite_redeem($1)::text", inviteHash).Scan(&id)
	})
	if err != nil || id == nil {
		return "", translateAccountError(err)
	}
	return *id, nil
}

func (postgresAccountStore) LinkCodeProblem(ctx context.Context, actor, inviteHash, expected string) (string, error) {
	var reason string
	err := withUserTransaction(ctx, actor, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, "SELECT link_code_problem($1,$2)", inviteHash, expected).Scan(&reason)
	})
	return reason, translateAccountError(err)
}

func (postgresAccountStore) LinkRequestStatus(ctx context.Context, actor, linkID string) (string, error) {
	var status *string
	err := withUserTransaction(ctx, actor, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, "SELECT link_request_status($1::uuid)", linkID).Scan(&status)
	})
	if err != nil || status == nil {
		return "", translateAccountError(err)
	}
	return *status, nil
}

func (postgresAccountStore) RevokeLink(ctx context.Context, actor, linkID string) (bool, error) {
	return actorBool(ctx, actor, "SELECT link_revoke($1::uuid)", linkID)
}

func (postgresAccountStore) Links(ctx context.Context, actor string) ([]caregiverLink, error) {
	links := []caregiverLink{}
	err := withUserTransaction(ctx, actor, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, `SELECT id::text, user_id::text, user_name, user_email,
			caregiver_id::text, caregiver_name, caregiver_email, status, initiated_by,
			share_location, live_location, sos_alerts, allow_calls, share_memories, share_photos,
			show_activity, created_at, approved_at, invite_expires_at, share_camera FROM links_list()`)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var item caregiverLink
			if err := rows.Scan(&item.ID, &item.UserID, &item.UserName, &item.UserEmail,
				&item.CaregiverID, &item.CaregiverName, &item.CaregiverEmail, &item.Status, &item.InitiatedBy,
				&item.ShareLocation, &item.LiveLocation, &item.SOSAlerts, &item.AllowCalls,
				&item.ShareMemories, &item.SharePhotos, &item.ShowActivity,
				&item.CreatedAt, &item.ApprovedAt, &item.InviteExpiresAt, &item.ShareCamera); err != nil {
				return err
			}
			links = append(links, item)
		}
		return rows.Err()
	})
	return links, err
}

func (postgresAccountStore) LinkAllows(ctx context.Context, actor, userID, permission string) (bool, error) {
	return actorBool(ctx, actor, "SELECT caregiver_link_allows($1::uuid,$2)", userID, permission)
}

func (postgresAccountStore) LinkedCaregivers(ctx context.Context, actor, permission string) ([]string, error) {
	ids := []string{}
	err := withUserTransaction(ctx, actor, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, "SELECT caregiver_id::text FROM linked_caregivers($1)", permission)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var id string
			if err := rows.Scan(&id); err != nil {
				return err
			}
			ids = append(ids, id)
		}
		return rows.Err()
	})
	return ids, err
}

func (postgresAccountStore) ShareLocation(ctx context.Context, actor string, latitude, longitude float64, accuracy *float32) (bool, error) {
	return actorBool(ctx, actor, "SELECT location_share($1,$2,$3)", latitude, longitude, accuracy)
}

func (postgresAccountStore) StopSharingLocation(ctx context.Context, actor string) error {
	return actorExec(ctx, actor, "SELECT location_stop_sharing()")
}

func (postgresAccountStore) UserLocation(ctx context.Context, actor, userID string) (*sharedLocation, error) {
	var location *sharedLocation
	err := withUserTransaction(ctx, actor, func(tx pgx.Tx) error {
		var item sharedLocation
		err := tx.QueryRow(ctx, "SELECT latitude, longitude, accuracy_m, recorded_at FROM caregiver_user_location($1::uuid)", userID).
			Scan(&item.Latitude, &item.Longitude, &item.AccuracyM, &item.RecordedAt)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil
		}
		if err == nil {
			location = &item
		}
		return err
	})
	return location, err
}

func (postgresAccountStore) CreateSOS(ctx context.Context, actor, kind string, latitude, longitude *float64) (string, error) {
	var id string
	err := withUserTransaction(ctx, actor, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, "SELECT sos_create($1,$2,$3)::text", kind, latitude, longitude).Scan(&id)
	})
	return id, translateAccountError(err)
}

func (postgresAccountStore) UpdateSOS(ctx context.Context, actor, alertID, action string) (bool, error) {
	function := map[string]string{"cancel": "sos_cancel", "acknowledge": "sos_acknowledge", "resolve": "sos_resolve"}[action]
	if function == "" {
		return false, errAccountForbidden
	}
	return actorBool(ctx, actor, "SELECT "+function+"($1::uuid)", alertID)
}

func (postgresAccountStore) SOSAlerts(ctx context.Context, actor string) ([]sosAlert, error) {
	alerts := []sosAlert{}
	err := withUserTransaction(ctx, actor, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, `SELECT id::text, user_id::text, user_name, kind, status, latitude, longitude,
			created_at, acknowledged_by_name, acknowledged_at, closed_at FROM sos_list()`)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var item sosAlert
			if err := rows.Scan(&item.ID, &item.UserID, &item.UserName, &item.Kind, &item.Status, &item.Latitude,
				&item.Longitude, &item.CreatedAt, &item.AcknowledgedByName, &item.AcknowledgedAt, &item.ClosedAt); err != nil {
				return err
			}
			alerts = append(alerts, item)
		}
		return rows.Err()
	})
	return alerts, err
}
