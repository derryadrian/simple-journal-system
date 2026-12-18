defmodule SimpleJournalSystemWeb.AdminController do
  use SimpleJournalSystemWeb, :controller

  alias SimpleJournalSystem.Accounts

  def export_users(conn, params) do
    # Filters come from query params
    csv = Accounts.export_users_csv(export_filters(params))

    conn
    |> put_resp_header("content-type", "text/csv")
    |> put_resp_header("content-disposition", "attachment; filename=users_export.csv")
    |> send_resp(200, csv)
  end

  # Param query berupa teks; ubah ke filter bertipe yang dimengerti Accounts.list_users/1.
  defp export_filters(params) do
    %{
      search: blank_to_nil(params["search"]),
      role_id: to_int(params["role_id"]),
      journal_id: to_int(params["journal_id"]),
      disabled: if(params["disabled"] in ["true", "1"], do: true, else: nil)
    }
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
  end

  defp blank_to_nil(value) when is_binary(value) do
    if String.trim(value) == "", do: nil, else: String.trim(value)
  end

  defp blank_to_nil(_value), do: nil

  defp to_int(value) when is_binary(value) do
    case Integer.parse(value) do
      {int, ""} -> int
      _ -> nil
    end
  end

  defp to_int(_value), do: nil
end
