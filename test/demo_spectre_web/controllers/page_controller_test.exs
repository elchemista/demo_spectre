defmodule DemoSpectreWeb.PageControllerTest do
  use DemoSpectreWeb.ConnCase

  test "GET / renders the showcase", %{conn: conn} do
    conn = get(conn, ~p"/")
    page = conn |> html_response(200) |> LazyHTML.from_document()
    assert LazyHTML.text(page) =~ "Spectre"
    assert LazyHTML.query(page, "button[phx-click=quick]:not([disabled])") |> Enum.empty?()
  end
end
